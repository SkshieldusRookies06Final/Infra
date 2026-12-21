# modern-nifi 실제 실행 및 검증 이력

| 실행 일시 (KST) | 수행 작업 및 명령어 | 실행 환경 | 검증 결과 |
| :--- | :--- | :--- | :--- |
| **2026-12-07 21:30** | `./nifi-ctl.sh up` 및 `NIFI_WEB_PROXY_HOST` 매핑 적용 | WSL2 Ubuntu / `nerdctl` | `nifi-collector(:8090)` HTTPS 기동 및 HTTP 400 SNI 오류 해결 |
| **2026-12-08 10:18** | NiFi 2.13.0 7단계 CEF-to-ECS 플로우 검증 및 스냅샷 추출 | `nifi-collector` + `Control-Plane(:8080)` | `APT_FireEye_NX_NiFi2.13.0_clean.json` 및 `ZeroLog_NiFi2_Verified_Backup_20261208_101834.zip` 생성 |
| **2026-12-08 17:32** | WAF·CloudTrail·Fluent (`200/403/404`) 샘플 4종 생성 및 클라우드 번들 패키징 | `modern-nifi/samples/` | `zerolog-cloud-bundle-20261208_1732.zip` (SHA256 검증 포함) GCS 업로드 완료 |
| **2026-12-09 15:40** | `Zoose/terraform-1` -> `modern-nifi/terraform-1` 경계 이관 | `Login-Local` (`dev` 브랜치) | 수집 코어 및 IaC 책임 경계 통합 완료 |
| **2026-12-14 11:00** | `modern-nifi/terraform-1` -> `_archive/terraform-1` 이관 및 `On-ks/aws-k3s-soc` 통합 | `Login-Local` (`dev` 브랜치) | ALB + WAFv2 + CloudWatch Logs + K3s Spot 단일 IaC 일원화 완료 |
