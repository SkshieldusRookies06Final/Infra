#!/usr/bin/env bash
# G-12 인수조건 두 행을 떠 있는 환경에서 본다. ALB에 정상 요청 한 건을 보내고 나머지는 조회만 한다.
#   test_ops_target_webacl_blocks_only_blocklist · test_ops_target_request_is_logged
# ALB가 허용한 주소(팀 공인 IP)에서 돌린다.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export AWS_DEFAULT_REGION="${AWS_REGION:-ap-northeast-2}" AWS_PAGER="" MSYS_NO_PATHCONV=1
ALB_NAME="${ALB_NAME:-zerolog-target-alb}"
LOG_GROUP="${LOG_GROUP:-aws-waf-logs-soc}"
PREFIX="${COLLECT_BLOCKLIST_RULE_PREFIX:-soc-blocklist}"
LIMIT="${WAF_LOG_ARRIVE_SECONDS:-180}" # G-12 명세 waf_log_arrive_seconds
SLEEP="${SLEEP:-5}"
PY="$(command -v python3 || command -v python)"

read -r ARN DNS < <(aws elbv2 describe-load-balancers --names "${ALB_NAME}" \
  --query 'LoadBalancers[0].[LoadBalancerArn,DNSName]' --output text) || { echo "FAIL ALB를 찾지 못했다: ${ALB_NAME}"; exit 1; }

echo "--- test_ops_target_webacl_blocks_only_blocklist"
aws wafv2 get-web-acl-for-resource --resource-arn "${ARN}" --output json | "${PY}" "${HERE}/check_webacl.py" "${PREFIX}"

echo "--- test_ops_target_request_is_logged"
MARK="g12-$("${PY}" -c 'import uuid; print(uuid.uuid4().hex)')"
START="$("${PY}" -c 'import time; print(int(time.time() * 1000) - 60000)')"
CODE="$(curl -s -m 20 -o /dev/null -w '%{http_code}' "http://${DNS}/?check=${MARK}")" || true
[ "${CODE}" = "200" ] || { echo "FAIL 응답이 200이 아니다: ${CODE}"; exit 1; }
echo "PASS 응답 200"
SECONDS=0

while :; do
  FOUND="$(aws logs filter-log-events --log-group-name "${LOG_GROUP}" --start-time "${START}" \
    --filter-pattern "\"${MARK}\"" --query 'events[].message' --output json)"
  ACTIONS="$("${PY}" -c 'import json, sys; print(*[json.loads(m)["action"] for m in json.loads(sys.argv[1])])' "${FOUND}")"
  TOOK="${SECONDS}"
  [ -z "${ACTIONS}" ] || break
  [ "${TOOK}" -lt "${LIMIT}" ] || { echo "FAIL ${LIMIT}초 안에 기록이 오지 않았다"; exit 1; }
  sleep "${SLEEP}"
done
[ "${ACTIONS}" = "ALLOW" ] || { echo "FAIL 통과 기록 1건이 아니다: '${ACTIONS}'"; exit 1; }
echo "PASS ${LOG_GROUP}에 통과 기록 1건 (${TOOK}초 안에 도착, 기준 ${LIMIT}초)"
