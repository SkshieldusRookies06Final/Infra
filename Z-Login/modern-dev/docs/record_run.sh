#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEV_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
HIST_FILE="${SCRIPT_DIR}/02-execution-history.md"
TS_KST=$(TZ='Asia/Seoul' date '+%Y-%m-%d %H:%M')

TSC_RES="FAIL"
if (cd "${DEV_DIR}" && npx tsc --noEmit >/dev/null 2>&1); then
  TSC_RES="PASS"
fi
HEALTH_RES=$(curl -sf http://localhost:8080/actuator/health 2>/dev/null || echo "DOWN")
REDIS_RES=$(nerdctl exec nifi-redis redis-cli ping 2>/dev/null || echo "DOWN")

echo "| **${TS_KST}** | \`./docs/record_run.sh\` 개발 스택 검증 | \`modern-dev\` (5종 스택) | \`tsc=${TSC_RES}\`, Control-Plane=\`${HEALTH_RES}\`, Redis=\`${REDIS_RES}\` |" >> "${HIST_FILE}"
echo "[기록 완료] ${TS_KST} KST -> ${HIST_FILE}"
