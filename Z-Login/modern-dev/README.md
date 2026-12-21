# modern-dev — 프론트엔드 및 Spring 백엔드 경량 개발 환경 (`modern-dev/`)

`modern-dev`는 NiFi 2.13.0이나 Spark 3.5.1 없이 **필수 5종 백엔드·데이터 코어만 기동**하여 React 19 UI와 Spring Boot API를 빠르게 개발·검증하기 위한 독립 환경입니다. `.env`와 `.env.secrets`는 `SSOT/scripts/sync_ssot.py`에서 자동 배포됩니다.

## 1. 개발용 경량 스택 구성 (`nerdctl-compose.dev.yml`)

| 서비스 | 컨테이너명 | 포트 | 역할 |
| :--- | :--- | :--- | :--- |
| `control-plane` | `nifi-control-plane` | `8080` | REST API 게이트웨이 및 로그 인제스트/피드 엔드포인트 |
| `elasticsearch` | `nifi-elasticsearch` | `9200` | `logs-waf-*`, `logs-cloudtrail-*`, `logs-fluent-*`, `logs-dlq` 저장소 |
| `kafka` | `nifi-kafka` | `9092` | KRaft 4.3.2 메시지 브로커 (`logs.normalized`, `alerts.new`) |
| `postgres` | `nifi-postgres` | `5432` | PostgreSQL 17 감사 로그 및 정책 메타데이터 DB |
| `redis` | `nifi-redis` | `6379` | Redis 8.2 중복 이벤트 제거(Dedup) 및 실시간 캐시 |

## 2. 개발 워크플로 명령어 (`dev-ctl.sh`)

```bash
# 0. 상위 SSOT에서 .env / .env.secrets 동기화
python3 ../../SSOT/scripts/sync_ssot.py --target local

# 1. 필수 5종 기동 + 테스트 로그 주입 + Vite 개발 서버(:5173) 원클릭 실행
./dev-ctl.sh dev-full

# 2. 필수 5종 컨테이너만 개별 제어
./dev-ctl.sh infra-up
./dev-ctl.sh infra-ps
./dev-ctl.sh infra-down

# 3. 샘플 데이터 주입 및 초기화 (WAF, CloudTrail, Fluent, DLQ)
./seed_mock_logs.sh seed
./seed_mock_logs.sh clear

# 4. TypeScript 정적 검증 및 프로덕션 번들 빌드
npx tsc --noEmit
./dev-ctl.sh build

# 5. Docker Hub 푸시 및 운영 스택(modern-nifi) 무중단 반영
./dev-ctl.sh publish <DOCKERHUB_ID> v1.0.0
./dev-ctl.sh apply-nifi <DOCKERHUB_ID> v1.0.0
```
