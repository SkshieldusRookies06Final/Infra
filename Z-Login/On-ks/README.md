# ZeroLog AWS 관제 인프라 배포 가이드 (A안: EC2 modern-nifi 직행)

- 기준일: 2026-12-21 / 리전: `ap-northeast-2` / KeyPair: `zerolog-soc-key`
- 배포 방식: **A안** (`terraform`으로 VPC/ALB/WAFv2/CloudTrail/Spot EC2 구성 후, 해당 EC2에 `Z-Login/modern-nifi` 스택 14개 컨테이너와 `scripts/aws_collector/collect_aws_logs.py`를 직접 실행)
- 보류 항목: `Z-Login/On-ks/aws-k3s-soc/k8s/zerolog-k3s-stack.yaml`은 현재 `zerolog-frontend:dev` 1개만 정의되어 있어 A안에서는 적용하지 않음 (추후 B안 K3s 매니페스트 확장 시 사용)
- 폐기 항목: `Z-Login/On-ks/aws-k3s-soc/scripts/cw_to_nifi.py` (`ListenHTTP 8889` 레거시 방식) 미사용

> 구 설계(S3+SQS, SeaTunnel Zeta, OpenSearch 2.18.0, Valkey 8.0)와 현재 실구현(`modern-nifi` + CloudWatch Logs 폴링)은 구성이 다르므로 문서를 혼용하지 않는다.

---

## 1. 스택 버전 기준 (SSOT / `verify-nifi.sh` 검증 기준)

| 계층 | 이미지 / 버전 |
|---|---|
| Data Tier | `elasticsearch-oss:7.10.0`, `kibana-oss:7.10.1`, `apache/kafka:4.3.2`, `postgres:17-alpine` (17.12), `redis:8.2-alpine` (8.2.13) |
| App Tier | `apache/nifi:2.13.0`, `bitnamilegacy/spark:3.5.1`, `bluejck10113/zerolog-backend-spring:dev` |
| DMZ Tier | `owasp/modsecurity-crs:nginx-alpine`, `bluejck10113/zerolog-frontend:dev`, `grafana/grafana:11.3.0`, `fluent-bit:5.2.1` |

Kafka KRaft 토픽 (8개): `logs.raw.waf`, `logs.raw.trail`, `logs.raw.juice`, `logs.normalized`, `logs.dlq.pre-normalize`, `logs.dlq.post-normalize`, `alerts.new`, `rules.changed`

---

## 2. 파트별 AWS 리소스 및 데이터 흐름

| 담당 파트 | 주요 리소스 (`waf_cloudtrail.tf` 기준) | 저장소 / 전달 경로 | 확인 포인트 |
|---|---|---|---|
| **방화벽 (AWS WAFv2)** | `${var.project_name}-web-acl`, IP Set `${var.project_name}-soar-blocklist` (`ZeroLogSoarBlocklist`, `AWSManagedRulesCommonRuleSet`, `AWSManagedRulesSQLiRuleSet`), ALB `${var.project_name}-alb`, TG `${var.project_name}-tg` | CloudWatch Logs `aws-waf-logs-${var.project_name}` (정책 `${var.project_name}-waf-cw-delivery`) | `authorization` 헤더 마스킹 및 차단 로그 적재 확인 |
| **감사 (CloudTrail)** | `${var.project_name}-trail` | S3 (`aws_s3_bucket.cloudtrail_logs`) + CloudWatch Logs `/aws/cloudtrail/${var.project_name}` (Role `${var.project_name}-cloudtrail-cw-role-*`, Policy `${var.project_name}-cloudtrail-cw-write`) | CloudWatch 스트림 전달 여부 및 `eventTime`/`eventName` 확인 |
| **수집기 (Python)** | `scripts/aws_collector/collect_aws_logs.py` | CloudWatch Logs 폴링 → Kafka `logs.raw.waf`, `logs.raw.trail` | 원본 JSON 그대로 발행 (`--dry-run` 기준 `log_type` 미포함), `--help`로 `aws` 모드 옵션·환경변수 확인 |
| **정규화 (Kafka + NiFi)** | `nifi-kafka:9092`, NiFi `2.13.0` (`https://HOST:8090`) | `logs.raw.*` → `logs.normalized` (오류 건 → `logs.dlq.pre-normalize`) | NiFi 정규화 결과 `log_type: "waf"` / `"cloudtrail"` 및 CEF 필드 매핑 확인 (`logs.raw.waf`에 Fluent Bit 로그 혼재 시 `AWS_WAF__` 빈 값 주의) |
| **탐지 / 관제** | Spark `3.5.1` (`cef_rule_and_xgboost.py`), Spring Control-Plane(`8080`), Frontend(`18080` WAF 경유) | PG `17.12`, Redis `8.2.13`, ES `7.10.0`, Kibana `7.10.1`, Grafana `11.3.0` | `alerts.new`, ES 인덱스, 대시보드 정상 반영 확인 (계약 버전 `v1.1.0`) |

---

## 3. 단계별 배포 및 검증 순서

### Phase 0. 사전 준비 및 시크릿 정합성
1. `SSOT/secrets.local.env` 생성 (Git 추적 금지) — 최소한 `10_service_accounts.sh`가 요구하는 DB 비밀번호 6개 키(`AUTH_DB_PASSWORD`, `DETECT_DB_PASSWORD`, `NIFI_DB_PASSWORD`, `ALERT_DB_PASSWORD`, `REPORT_DB_PASSWORD`, `ML_EXPORT_DB_PASSWORD`)와 필수 시크릿을 **강력한 값으로** 설정한다. 로컬 임시값(`change_me_*`)은 AWS에서 재사용하지 않는다.
2. `Z-Login/On-ks/aws-k3s-soc/terraform.tfvars`의 `project_name` 및 `.gitignore`(`terraform.tfvars`, `scripts/aws_collector/.venv/`, `.collector_state.json`) 설정을 확인한다.
3. SSOT 동기화로 `.env` / `.env.secrets`를 생성한다 (`sync_ssot.py`는 `SSOT/secrets.local.env`가 존재할 때만 `.env.secrets`를 복사한다).
   ```bash
   python3 SSOT/scripts/sync_ssot.py --target local
   ```

### Phase 1. 로컬 파이프라인 사전 검증 (완료 기준)
```bash
# modern-nifi 기동 및 검증
cd Z-Login/modern-nifi
sudo ./nifi-ctl.sh up
sudo ./verify-nifi.sh

# AWS 수집기 mock -> Kafka -> NiFi 정규화 검증
cd ../../scripts/aws_collector
source .venv/bin/activate
python3 collect_aws_logs.py --mode mock --once --dry-run
KAFKA_BOOTSTRAP_SERVERS=nifi-kafka:9092 python3 collect_aws_logs.py --mode mock --once
```
통과 기준:
- `verify-nifi.sh`: `Control-Plane (8080): {"status":"UP"}`, `Kafka` 7개 토픽 존재, `NiFi Validation Errors: 0`, `No OOM events`
- `logs.normalized`: mock WAF(`203.0.113.45`, `BLOCK`, `403`, `/login`, `KR`) 및 CloudTrail(`198.51.100.12`, `UpdateIPSet`, `wafv2.amazonaws.com`) 매핑 확인
- `logs.dlq.pre-normalize`: mock 페이로드 유입 없음

### Phase 2. AWS 인프라 배포 (Terraform)
```bash
cd Z-Login/On-ks/aws-k3s-soc
terraform init
terraform validate
terraform plan
terraform apply
```
확인 사항:
- `k3s_spot_asg.tf` override: `r6i