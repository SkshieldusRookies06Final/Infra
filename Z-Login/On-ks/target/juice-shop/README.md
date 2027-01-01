# G-12 관제 대상 — Juice Shop과 웹 방화벽

| 무엇 | 정본 | 쓰는 곳 |
|---|---|---|
| ALB · 웹 ACL · WAF 로그 그룹 | `Z-Login/On-ks/terraform/target-waf/waf_alb.tf` | `infra_03/terraform/daily/modules/target-waf/main.tf`가 사본이다. 여기를 고치면 다시 복사한다 |
| Juice Shop 컨테이너 | `docker-compose.yml` | `infra_03/terraform/daily/target_ec2.tf`의 시작 스크립트에 같은 내용이 들어 있다 |

VPC · 서브넷 · EC2 · IMDS 설정은 G-03이 만든다. 이 모듈은 그 값을 변수로 받는다.

## 확인
```bash
# 인수조건 두 행 — ALB가 허용한 팀 공인 IP에서. 정상 요청 한 건을 보내고 나머지는 조회만 한다
bash Z-Login/On-ks/terraform/target-waf/test_ops_target_waf.sh
# 컨테이너 격리 — 관제 대상 EC2 안에서(Session Manager로 접속)
sudo bash check_isolation.sh
# 설정이 명세대로인지 — 어디서나. INFRA_03을 주면 G-03의 사본과 같은지도 본다
python3 Z-Login/On-ks/terraform/target-waf/test_waf_alb_static.py
python3 Z-Login/On-ks/scripts/target/test_juiceshop_static.py
# 확인 스크립트가 잘못을 잡아내는지 — 어디서나. AWS에 닿지 않는다
bash Z-Login/On-ks/terraform/target-waf/test_target_waf_offline.sh
bash Z-Login/On-ks/scripts/target/test_check_isolation_offline.sh
```

저녁 종료 뒤에는 지워졌는지 본다. 셋 다 `0`이어야 한다.
```bash
export AWS_DEFAULT_REGION=ap-northeast-2
aws elbv2 describe-load-balancers --query "length(LoadBalancers[?LoadBalancerName=='zerolog-target-alb'])" --output text
aws wafv2 list-web-acls --scope REGIONAL --query "length(WebACLs[?Name=='Login-acl'])" --output text
aws logs describe-log-groups --log-group-name-prefix aws-waf-logs-soc --query 'length(logGroups)' --output text
```

## AWS 확인 기록
계정 번호 · 공인 IP · 로그 내용은 적지 않는다.

| 태스크 | 확인한 것 | 결과 |
|---|---|---|
| G12-T-002 | `test_ops_target_webacl_blocks_only_blocklist` | 12-30 통과. 관리형 3개 세기, 차단은 `soc-blocklist` 하나 |
| G12-T-002 | `test_ops_target_request_is_logged` | 12-30 통과. 응답 200, 통과 기록 1건이 19초에 도착(기준 180초) |
| G12-T-001 | `check_isolation.sh` | 12-30 11개 통과 |
| G12-T-002 | 저녁 종료 뒤 ALB · 웹 ACL · 로그 그룹 0 | 12-30 통과. 셋 다 0 |
| G12-T-002 | 차단 목록에 넣은 주소가 403을 받는다 | 아직. 01-04에 본다. 떠 있는 차단 목록을 바꿔야 해서 팀과 때를 맞춘다 |

## 남은 위험
- 컨테이너가 호스트를 벗어나는 경우는 막지 못한다.
- 이미지가 `latest`라 다시 띄운 날 판이 바뀔 수 있다. 판을 고정하려면 `docker-compose.yml`과 `target_ec2.tf`를 함께 고친다.
