# 2단계: modern-dev 경량 개발 환경 구성 및 실행 가이드

## 1. 실행 환경 및 필수 설치 항목
- **권장 노드:** 개발용 노트북 또는 워크스테이션 (WSL2 Ubuntu / 16GB~32GB RAM)
- **필수 설치 패키지:**
  - `nerdctl` (`nerdctl compose` 지원)
  - `Node.js` (v20 이상 권장) 및 `npm` (`vite`, `tsc` 실행용)
  - `JDK 17+` 및 `Maven` (Spring Boot 백엔드 기능 추가 시)
- **구성 특징:** 무거운 NiFi(`4 GiB`)와 Spark(`8 GiB`)를 제외하고 **필수 5종(`ES 7.10.0`, `Kafka 4.3.2`, `PG 17`, `Redis 8.2`, `Control-Plane`)**만 기동합니다.

## 2. 단계별 실행 명령어

### A. SSOT 동기화 + 필수 5종 코어 기동 + Vite(`:5173`) 원클릭 실행
```bash
cd /mnt/c/Users/bluej/Desktop/Final-P/Login-Local
python3 SSOT/scripts/sync_ssot.py --target local

cd Z-Login/modern-dev
./dev-ctl.sh dev-full
```

### B. 컨테이너 및 테스트 로그 개별 제어
```bash
# 필수 5종 컨테이너만 기동 / 상태 확인 / 중지
./dev-ctl.sh infra-up
./dev-ctl.sh infra-ps
./dev-ctl.sh infra-down

# WAF, CloudTrail, Fluent, DLQ 샘플 6건 주입 및 초기화
./seed_mock_logs.sh seed
./seed_mock_logs.sh clear
```

### C. 정적 타입 검증 및 운영 스택(`modern-nifi`) 배포
```bash
npx tsc --noEmit
./dev-ctl.sh build
./dev-ctl.sh publish <DOCKERHUB_ID> v1.0.0
./dev-ctl.sh apply-nifi <DOCKERHUB_ID> v1.0.0
```
