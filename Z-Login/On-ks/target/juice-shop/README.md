# G-12 관제 대상 — Juice Shop과 웹 방화벽

| 무엇 | 정본 | 쓰는 곳 |
|---|---|---|
| ALB · 웹 ACL · WAF 로그 그룹 | `Z-Login/On-ks/terraform/target-waf/waf_alb.tf` | `infra_03/terraform/daily/modules/target-waf/main.tf`가 사본이다. 여기를 고치면 다시 복사한다 |
| Juice Shop 컨테이너 | `docker-compose.yml` | `infra_03/terraform/daily/target_ec2.tf`의 시작 스크립트에 같은 내용이 들어 있다 |

VPC · 서브넷 · EC2 · IMDS 설정은 G-03이 만든다. 이 모듈은 그 값을 변수로 받는다.

## 확인
```bash
# 인수조건 두 행 — 팀 공인 IP에서
bash Z-Login/On-ks/terraform/target-waf/test_ops_target_waf.sh
# 컨테이너 격리 — 관제 대상 EC2 안에서(Session Manager로 접속)
sudo bash check_isolation.sh
```
