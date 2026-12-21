# 1단계: modern-nifi 환경 구성 및 실행 런북

## 1. 실행 환경 및 필수 설치 항목
- **권장 노드:** 메인 워크스테이션 (AMD Ryzen 9 PRO 7945 / 32GB RAM / WSL2 Ubuntu)
- **필수 설치 패키지:**
  - `containerd` 및 `nerdctl` (`nerdctl compose` 지원 버전)
  - `curl`, `python3` (NiFi REST API 인증 및 Kafka/Zoose E2E 검증)
  - `terraform` (`On-ks/aws-k3s-soc/` 클라우드 프로비저닝 실행 시)
- **사전 준비:** 리포지토리 루트의 `SSOT/secrets.local.env` 작성 후 `python3 SSOT/scripts/sync_ssot.py --target local` 실행

## 2. 단계별 실행 명령어

### A. SSOT 동기화 및 3계층 수집·저장 코어 기동 (`data`, `app`, `dmz`)
```bash
cd /mnt/c/Users/bluej/Desktop/Final-P/Login-Local
python3 SSOT/scripts/sync_ssot.py --target local

cd Z-Login/modern-nifi
./nifi-ctl.sh up
./verify-nifi.sh
```

### B. NiFi 2.13.0 파이프라인 복원 및 Kafka(`PLAINTEXT`) 자동 연동
1. 브라우저에서 `https://127.0.0.1:8090/nifi` 접속 후 `.env.secrets`의 `NIFI_SINGLE_USER_USERNAME` / `PASSWORD`로 로그인합니다.
2. Process Group Import에서 `APT_FireEye_NX_NiFi2.13.0_clean.json`을 업로드합니다.
3. `./nifi-ctl.sh sync-flow`를 실행해 `Kafka3ConnectionService(bootstrap.servers=nifi-kafka:9092, security.protocol=PLAINTEXT)`와 `PublishKafka(Topic Name=logs.normalized)`를 자동 동기화합니다.

### C. Terraform 인프라 검증 및 스택 종료
```bash
# Terraform 문법 및 계획 확인
cd "/mnt/c/Users/user/Desktop/최-프/인프라/제로로그/Login-Local/Z-Login/On-ks/aws-k3s-soc"
terraform init -backend=false && terraform validate

# 운영 스택 중지
cd ..
./nifi-ctl.sh down
```

## 3. EKS 3분할 · EC2 인스턴스 코드 기반 명세
- AWS 인프라 스펙 및 운영 명령어는 `On-ks/aws-k3s-soc/docs/02-architecture-and-spec.md`를 참조합니다.
- AWS K3s Spot 및 CloudWatch Logs 배포·파기 절차는 `On-ks/aws-k3s-soc/docs/01-setup-and-runbook.md`를 참조합니다.
