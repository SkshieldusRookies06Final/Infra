#!/usr/bin/env bash
# 백업이 어디서 실패하든 0이 아닌 값으로 끝나고 latest.json이 그대로인지, 종료(down.sh)가 환경을 지우지 않는지 본다.
# 가짜 aws · kubectl · terraform으로 돌린다. 실제 계정에 닿지 않는다.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DOWN_SH="${DOWN_SH:-${ROOT}/infra_03/k8s/scripts/down.sh}"
FAKE="$(mktemp -d)"
export FAKE
trap 'rm -rf "${FAKE:?}"' EXIT
mkdir -p "${FAKE}/bin"
for c in aws kubectl terraform; do cp "${ROOT}/scripts/backup/fake_env.py" "${FAKE}/bin/${c}"; chmod +x "${FAKE}/bin/${c}"; done
export PATH="${FAKE}/bin:${PATH}" DRAIN_TRIES=2 DRAIN_SLEEP=0 ES_LOCAL_PORT="${ES_LOCAL_PORT:-19211}"
S3="${FAKE}/s3/zerolog-backup-ap-northeast-2/snapshots"
BAD=0
check() { if "${@:2}"; then echo "PASS $1"; else echo "FAIL $1"; BAD=1; fi; }
no() { ! "$@"; }

cat > "${FAKE}/state.json" <<'J'
{"offset": 10, "ingress": true, "replicas": {}, "pg": {
  "alert.alerts": [["1", "NEW"], ["2", "ACK"], ["3", "CLOSED"], ["4", "CLOSED"]], "detect.detect_rules": []},
 "es": {"events-2026.12.28": {"a": {"message": "가"}, "b": {}}, "events-2026.12.29": {"c": {}}}}
J

backup() { BREAK="${1:-}" bash "${ROOT}/scripts/backup/02_backup_before_teardown.sh" > "${FAKE}/out" 2>&1; }

if ! backup; then cat "${FAKE}/out"; echo "FAIL 정상 백업"; exit 1; fi
echo "PASS 정상 백업"
check "기록한 건수" python3 -c '
import json, sys
c = json.load(open(sys.argv[1]))["counts"]
sys.exit(not (c["es_doc_count"] == 3 and c["pg_alert_count"] == 4 and c["pg_alerts_by_status"] == {"NEW": 1, "ACK": 1, "CLOSED": 2}))
' "${S3}/latest.json"
cp "${S3}/latest.json" "${FAKE}/yesterday.json"

for b in bucket public inflow lag queue pg_dump pg_restore es upload truncated; do
  check "실패하면 멈춘다: ${b}" no backup "${b}"
  check "  latest.json 그대로" cmp -s "${S3}/latest.json" "${FAKE}/yesterday.json"
done
check "ALLOW_NIFI_QUEUE=1이면 큐가 남아도 진행" env ALLOW_NIFI_QUEUE=1 BREAK=queue \
  bash "${ROOT}/scripts/backup/02_backup_before_teardown.sh" > "${FAKE}/out2" 2>&1
tail -n 1 "${FAKE}/out2"

if [ -f "${DOWN_SH}" ]; then
  down() { BREAK="${1:-}" BACKUP_SCRIPT="${ROOT}/scripts/backup/02_backup_before_teardown.sh" REDMINE=0 bash "${DOWN_SH}" > "${FAKE}/out" 2>&1; }
  destroyed() { grep -Eq 'terraform .*destroy|kubectl delete' "${FAKE}/calls.log"; }
  : > "${FAKE}/calls.log"
  check "down.sh: 백업이 실패하면 실패로 끝난다" no down upload
  check "down.sh: 지우는 명령을 부르지 않는다" no destroyed
  : > "${FAKE}/calls.log"
  check "down.sh: 백업이 되면 끝까지 간다" down
  check "down.sh: 그때는 지운다" destroyed
else
  echo "SKIP down.sh가 없다(${DOWN_SH}). DOWN_SH=<경로>로 준다"
fi
exit "${BAD}"
