#!/usr/bin/env bash
set -euo pipefail

ALB_URL=$(terraform -chdir=terraform-eks output -raw alb_redmine_endpoint)

echo "=== [1] 정상 Redmine 로그인 페이지 접근 (200 OK) ==="
curl -s -o /dev/null -w "GET /login -> HTTP %{http_code}\n" "${ALB_URL}/login"

echo "=== [2] WAFv2 시나리오 1: SQL Injection (403 BLOCK) ==="
curl -s -o /dev/null -w "SQLi Query -> HTTP %{http_code}\n" "${ALB_URL}/login?user=admin%27%20OR%201=1--"

echo "=== [3] WAFv2 시나리오 2: LFI 경로 탐색 (403 BLOCK) ==="
curl -s -o /dev/null -w "LFI Path   -> HTTP %{http_code}\n" "${ALB_URL}/?file=../../../../etc/passwd"

echo "=== [4] WAFv2 시나리오 3: 공격 스캐너 User-Agent (403 BLOCK) ==="
curl -s -o /dev/null -w "Scanner UA -> HTTP %{http_code}\n" -A "sqlmap/1.7.11#stable" "${ALB_URL}/"

echo "=== [5] WAFv2 시나리오 4: Redmine 본문 예외 규칙 COUNT 검증 (통과) ==="
curl -s -o /dev/null -w "XSS Body (COUNT) -> HTTP %{http_code}\n" \
  -X POST "${ALB_URL}/login" \
  -d "username=test&notes=<script>alert(1)</script>"

echo "=== [6] CloudTrail 시나리오 1: Organizations 루트 정찰 시도 (AccessDenied) ==="
aws organizations describe-organization 2>&1 || true

echo "=== [7] CloudTrail 시나리오 2: Billing/Cost Explorer 정찰 시도 (AccessDenied) ==="
aws ce get-cost-and-usage \
  --time-period Start=2026-12-01,End=2026-12-14 \
  --granularity DAILY --metrics BlendedCost 2>&1 || true

echo ""
echo "시나리오 실행 완료. CloudWatch Logs 반영까지 WAF는 1~3분, CloudTrail은 3~5분 소요됩니다."
