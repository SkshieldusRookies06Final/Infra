# modern-nifi — 수집 · 정규화 · 코어 허브 및 IaC (`modern-nifi/`)

`modern-nifi`는 Zero-Log의 중앙 데이터 허브이자 3계층(`dmz`, `app`, `data`) 리소스 최적화 운영 스택입니다. 이미지 버전과 엔드포인트·시크릿은 상위 `SSOT/`에서 자동 동기화되며, 평소에는 `.env`와 `.env.secrets`를 분리 보관합니다.

## 1. 내부 구성

- **`dmz/`**: ModSecurity CRS WAF 게이트웨이(`18080:8080`, Traefik 충돌 방지), Nginx 프론트엔드 리버스 프록시(`nifi-frontend`), Grafana(`:3000`), WAF 로그 수집기(`nifi-waf-log-shipper`)
- **`app/`**: Apache NiFi 2.13.0 (`:8090`, 레거시 내부 수신 `:8889`), Apache Spark 3.5.1 (Master `:8081` / Cluster `:7077`, Worker UI `:8082`), Spring Boot Control-Plane API (`:8080`)
- **`data/`**: Elasticsearch 7.10.0 (`:9200`), Kibana 7.10.1 (`:5601`), Kafka KRaft 4.3.2 (`:9092`, `auto.create.topics.enable=false`), PostgreSQL 17 (`:5432`), Redis 8.2 (`:6379`), Fluent Bit(`:8888`)
- **`pipelines/`**: 실제 운영 Flow JSON (`CloudWatch_CEF_Normalizer_NiFi2.13.0.json`)
- **`data/postgres-init/`**: `legacy` 스키마 Control Plane 테이블(`detection_rules`, `alerts`, `audit_logs`) 및 `public` 스키마(G-01 `detect_rules`, `assets`, `geoip`, `blocked_ips`, `alerts` 등) 공존 초기화 SQL
- **`../On-ks/aws-k3s-soc/`**: 통합 AWS 클라우드 프로비저닝 IaC (구 `terraform-1/`은 `_archive/terraform-1/`로 이관)
- **`samples/`**: WAF · CloudTrail · Fluent 정상(`200`) / 차단(`403`) / 미존재(`404`) 검증용 샘플 로그

> **Control-Plane DB 스키마 분리 사양 (`app/nerdctl-compose.yml`)**
> `public.alerts`는 `alert_history`, `responses`, `blocked_accounts`의 FK 참조가 걸린 신규 계약 스키마이고, 현재 `zerolog-backend-spring:dev`는 `legacy` 스키마(3종 테이블) 구조로 동작합니다. `HTTP 500`(`SQLState: 23502`, `detection_id` NOT NULL 위반) 방지를 위해 `SPRING_DATASOURCE_URL`에 `?currentSchema=legacy,public`을 유지합니다.
> ```yaml
> SPRING_DATASOURCE_URL: jdbc:postgresql://postgres:5432/${POSTGRES_DB}?currentSchema=legacy,public
> ```

## 2. 운영 명령어

```bash
# 0. 상위 SSOT에서 .env / .env.secrets / CEF 스키마 동기화
python3 ../../SSOT/scripts/sync_ssot.py --target local

# 1. 전체 3계층 스택 기동, 7개 Kafka 토픽 생성 및 NiFi Flow 자동 동기화
./nifi-ctl.sh up

# 2. 이미 기동된 상태에서 NiFi Kafka3ConnectionService / ConsumeKafka / PublishKafka 설정만 재동기화
./nifi-ctl.sh sync-flow

# 3. 8단계 헬스체크 · 버전 · G-01 E2E 파이프라인(Kafka Raw 3종 -> NiFi -> ES/Zoose -> Alerts & DLQ) 검증
./verify-nifi.sh

# 4. 스택 중지
./nifi-ctl.sh down
```

### 접속 주소 (WSL 기준 예시)

| 서비스 | 접속 주소 | 비고 |
| :--- | :--- | :--- |
| **메인 진입점 (WAF · 프론트)** | `http://<WSL_IP>:18080/` | 헬스체크: `/healthz` |
| **NiFi UI** | `http://<WSL_IP>:8090/` | 내부 레거시 수신: `8889` |
| **Control Plane (Spring)** | `http://<WSL_IP>:8080/` | 헬스체크: `/actuator/health` |
| **Kibana / Grafana** | `http://<WSL_IP>:5601/` · `:3000/` | 로그 검색 · 메트릭 대시보드 |
| **Elasticsearch / Spark UI** | `http://<WSL_IP>:9200/` · `:8081/` | Worker UI: `:8082/` |

## 3. 파이프라인 확정 연동 사양 (G-01 SSOT 기준)

- **`Kafka3ConnectionService`**: `bootstrap.servers=nifi-kafka:9092`, `security.protocol=PLAINTEXT`
- **`ConsumeKafka` (Raw 3종 입력)**: `logs.raw.trail`, `logs.raw.waf`, `logs.raw.juice` 소비 후 토픽명 기준 `log_type` 매핑 및 CEF 정규화 수행 (단계적 전환 기간 중 레거시 `ListenHTTP:8889` 병행 유지)
- **`PublishKafka` (정규화 발행)**: `Topic Name=logs.normalized`, `Kafka Key=${src}`, `Transactions Enabled=false`, `acks=all`
- **Elasticsearch 직접 적재**: `InvokeHTTP`로 `logs-${logType}`(`logs-cloudtrail`, `logs-waf`, `logs-fluent`) 색인 적재
- **Pre/Post-Normalize DLQ**:
  - 정규화 실패(JSON 파싱 오류·필수 필드 누락) → `logs.dlq.pre-normalize` (`{"stage":"normalize","reason":"MISSING_REQUIRED","original":...}`)
  - 적재/탐지 실패(ES 적재 실패·Zoose 규칙/CEF 파싱 오류) → `logs.dlq.post-normalize` (`{"stage":"index"|"detect",...}`)
- **Kafka 8개 표준 토픽**: `logs.raw.trail`, `logs.raw.waf`, `logs.raw.juice`, `logs.normalized`, `alerts.new`, `logs.dlq.pre-normalize`, `logs.dlq.post-normalize`, `rules.changed`
- NiFi 2.13.0 Flow(`pipelines/CloudWatch_CEF_Normalizer_NiFi2.13.0.json`)는 `./nifi-ctl.sh up` 또는 `./nifi-ctl.sh sync-flow` 실행
