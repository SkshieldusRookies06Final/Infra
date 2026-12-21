#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HIST_FILE="${SCRIPT_DIR}/02-execution-history.md"
TS_KST=$(TZ='Asia/Seoul' date '+%Y-%m-%d %H:%M')

CP_STATUS=$(curl -sf http://localhost:8080/actuator/health 2>/dev/null || echo "DOWN")
ES_CODE=$(curl -s -o /dev/null -w "%{http_code}" http://localhost:9200 2>/dev/null || echo "000")
NIFI_CODE=$(curl -sk -o /dev/null -w "%{http_code}" https://127.0.0.1:8090/nifi-api/access/config 2>/dev/null || echo "000")
RUNNING_CNT=$(nerdctl ps --format '{{.Names}}' 2>/dev/null | grep -c '^nifi-' || echo "0")

echo "| **${TS_KST}** | \`./docs/record_run.sh\` 실시간 점검 | WSL2 / \`nerdctl\` (기동 ${RUNNING_CNT}개) | Control-Plane=\`${CP_STATUS}\`, ES=\`HTTP ${ES_CODE}\`, NiFi=\`HTTP ${NIFI_CODE}\` |" >> "${HIST_FILE}"
echo "[기록 완료] ${TS_KST} KST -> ${HIST_FILE}"
