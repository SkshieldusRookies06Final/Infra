#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$(cd "${SCRIPT_DIR}/../../terraform/zoose-target" && pwd)"
TARGET_URL="${1:-$(terraform -chdir="$TF_DIR" output -raw zoose_alb_url)}"

echo "=== 관제 대상 URL: $TARGET_URL ==="

echo "[1/5] 정상 트래픽 (Normal REST API / 정적 페이지 조회)"
for i in {1..5}; do
  curl -s -o /dev/null -w "Normal #$i -> HTTP %{http_code}\n" "${TARGET_URL}/rest/products/search?q=apple"
done

echo "[2/5] 이상탐지 시나리오 (비정상 HTTP Method / 과다 파라미터 / 급격한 버스트)"
for i in {1..15}; do
  curl -s -o /dev/null -X OPTIONS "${TARGET_URL}/api/Users?debug=true&trace=1&dump=all&iter=${i}"
done
echo "Anomaly burst 15건 전송 완료"

echo "[3/5] SQL Injection 공격 (OWASP CRS 942xxx / AWS SQLi RuleSet)"
curl -s -o /dev/null -w "SQLi Login -> HTTP %{http_code}\n" \
  -X POST "${TARGET_URL}/rest/user/login" \
  -H "Content-Type: application/json" \
  -d '{"email":"admin'\'' OR 1=1--","password":"test"}'
curl -s -o /dev/null -w "SQLi UNION -> HTTP %{http_code}\n" \
  "${TARGET_URL}/rest/products/search?q=apple%27%20UNION%20SELECT%201,2,3,4,5,6,7,8,9--"

echo "[4/5] LFI / Path Traversal 공격 (OWASP CRS 930xxx)"
curl -s -o /dev/null -w "LFI /etc/passwd -> HTTP %{http_code}\n" \
  "${TARGET_URL}/ftp?file=../../../../etc/passwd"
curl -s -o /dev/null -w "LFI win.ini -> HTTP %{http_code}\n" \
  "${TARGET_URL}/assets/..%2f..%2f..%2f..%2fwindows/win.ini"

echo "[5/5] 스캐너 공격 (악성 User-Agent 및 민감 경로 프로빙)"
for ua in "Nikto/2.1.6" "sqlmap/1.7.11" "Nuclei - Open-source project"; do
  curl -s -o /dev/null -w "Scanner [$ua] -> HTTP %{http_code}\n" \
    -A "$ua" "${TARGET_URL}/.env"
done

echo -e "\n=== 15초 대기 후 CloudWatch(WAF / CloudTrail) 실제 로그 적재 확인 ==="
sleep 15

echo "--- [A] AWS WAF CloudWatch 로그 최근 이벤트 (aws-waf-logs-zoose-target) ---"
aws logs filter-log-events \
  --log-group-name "aws-waf-logs-zoose-target" \
  --limit 5 \
  --query 'events[].message' --output text | head -n 10

echo "--- [B] CloudTrail CloudWatch 로그 최근 이벤트 (/aws/cloudtrail/zerolog-soc) ---"
aws logs filter-log-events \
  --log-group-name "/aws/cloudtrail/zerolog-soc" \
  --limit 3 \
  --query 'events[].message' --output text | head -n 6
