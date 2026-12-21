# 02. AWS 아키텍처 스펙 및 운영 명령어

## 1. AWS 리소스 스펙 (`ap-northeast-2`)
| 영역 | 리소스명 / 식별자 | 스펙 및 정책 |
| :--- | :--- | :--- |
| **Ingress / ALB** | `zerolog-soc-alb` / `zerolog-soc-tg` | Public ALB(HTTP 80) -> K3s NodePort `30080` (`/healthz`, 15초 간격 헬스체크) |
| **AWS WAFv2** | `zerolog-soc-web-acl` (`REGIONAL`) | 1) `ZeroLogSoarBlocklist` (SOAR IPSet 자동 차단)<br>2) `AWSManagedRulesCommonRuleSet`<br>3) `AWSManagedRulesSQLiRuleSet` |
| **CloudWatch Logs** | `aws-waf-logs-zerolog-soc`<br>`/aws/cloudtrail/zerolog-soc` | 보존 기간 14일, WAF 로그 내 `Authorization` 헤더 마스킹 적용 (SQS 미사용 직결 구조) |
| **Compute (Spot)** | `zerolog-soc-k3s-spot-asg` | Ubuntu 24.04 LTS, `r6i.xlarge` 우선 + `r6i.large` / `r6a.xlarge` / `r5.xlarge` 풀 (`min=1, max=2`), gp3 120GB |
| **보안 그룹** | `zerolog-soc-k3s-node-sg` | SSH(`22`), K3s API(`6443`), NiFi(`8090`)는 `admin_cidr`만 허용 / `30000-32767`은 ALB SG만 허용 |

## 2. 상태 조회 및 검증 명령어
### 로컬 & AWS 네트워크 · 리소스 일괄 조회
```bash
./scripts/search_aws_net.sh
```

### ALB 통과(200) 및 AWS WAFv2 SQLi 차단(403) 검증
```bash
ALB_URL=$(terraform output -raw alb_waf_endpoint)
curl -sI "${ALB_URL}/healthz" | head -n 2
curl -sI "${ALB_URL}/?id=1%20UNION%20SELECT%201,2--" | head -n 2

# WAFv2 로그 배달 버퍼(1~3분) 후 CloudWatch Logs 스트림 조회
aws logs filter-log-events --region ap-northeast-2 \
  --log-group-name "aws-waf-logs-zerolog-soc" \
  --limit 2 --query "events[].message" --output text
```

### CloudWatch Logs -> 로컬 `modern-nifi` 실시간 연동
```bash
nohup python3 ./scripts/cw_to_nifi.py > /tmp/cw_to_nifi.log 2>&1 &
tail -f /tmp/cw_to_nifi.log
```
