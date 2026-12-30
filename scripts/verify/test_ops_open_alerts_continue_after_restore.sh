#!/usr/bin/env bash
# test_ops_open_alerts_continue_after_restore
# 진짜 PostgreSQL 둘(어제 · 오늘)을 띄워 준비 → 백업 → 복원 → 새 이벤트를 차례로 돌린다. aws · kubectl은 가짜라 실제 계정에 닿지 않는다.
# 탐지 작업과 알림 저장은 여기 없다. 가짜 kubectl이 받은 탐지 결과를 G-07 명세의 저장 문장으로 넣어 대신한다.
#
#   필요한 것: PostgreSQL 실행 파일(initdb · psql …)과 G-03의 초기화 파일
#   PG_BIN=<폴더>          기본: PATH나 /usr/lib/postgresql/*/bin
#   INFRA_03=<infra_03>    기본: 저장소의 infra_03
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
INIT="${INFRA_03:-${ROOT}/infra_03}/k8s/data/postgres-init"
[ -d "${INIT}" ] || { echo "[중단] ${INIT} 가 없다. INFRA_03=<infra_03 폴더>로 준다"; exit 2; }
if [ -z "${PG_BIN:-}" ]; then
  PG_BIN="$(dirname "$(command -v initdb || find /usr/lib/postgresql -name initdb 2>/dev/null | sort | tail -n 1)" 2>/dev/null || true)"
fi
[ -x "${PG_BIN}/initdb" ] || { echo "[중단] PostgreSQL 실행 파일이 없다. PG_BIN=<폴더>로 준다"; exit 2; }

FAKE="$(mktemp -d)"
export FAKE
AS=()
if [ "$(id -u)" = "0" ]; then # PostgreSQL은 root로 뜨지 않는다
  AS=(runuser -u postgres --)
  chown postgres "${FAKE}"
fi
stop() { for d in yesterday today; do "${AS[@]}" "${PG_BIN}/pg_ctl" -D "${FAKE}/${d}" -m immediate stop >/dev/null 2>&1 || true; done; rm -rf "${FAKE:?}"; }
trap stop EXIT
BAD=0
check() { if "${@:2}" > "${FAKE}/out" 2>&1; then echo "PASS $1"; else echo "FAIL $1"; cat "${FAKE}/out"; BAD=1; fi; }
no() { ! "$@"; }

# 가짜 kubectl: Kafka에 넣기만 여기서 받고 나머지는 fake_env.py가 한다
mkdir -p "${FAKE}/bin" "${FAKE}/base"
cp "${ROOT}/scripts/backup/fake_env.py" "${FAKE}/bin/aws"
cp "${ROOT}/scripts/backup/fake_env.py" "${FAKE}/base/kubectl"
cat > "${FAKE}/bin/kubectl" <<'K'
#!/usr/bin/env python3
import json
import os
import subprocess
import sys

if "kafka-console-producer.sh" not in " ".join(sys.argv):
    os.execv(os.environ["FAKE"] + "/base/kubectl", ["kubectl"] + sys.argv[1:])
topic = sys.argv[sys.argv.index("--topic") + 1]
m = json.loads(sys.stdin.read().split("\t", 1)[1])
if topic != "alerts.new" or os.environ.get("BREAK") == "writer":
    sys.exit(0)
SAVE = """
WITH ins AS (
  INSERT INTO alert.alerts (detection_id, rule_id, engine, source_type, priority, group_key, matched_rules, occurred_at, detected_at)
  SELECT m->>'detection_id', m->>'rule_id', m->>'engine', m->>'source_type', m->>'priority', m->'group', m->'matched_rules',
         (m->>'occurred_at')::timestamptz, (m->>'detected_at')::timestamptz FROM (SELECT :'m'::jsonb AS m) x
  ON CONFLICT ON CONSTRAINT uq_alerts_detection_id DO NOTHING RETURNING id)
INSERT INTO alert.alert_history (alert_id, from_status, to_status, changed_by) SELECT id, NULL, 'NEW', 'SYSTEM' FROM ins;"""
if os.environ.get("BREAK") == "reopen":  # 알림 저장이 어제 알림을 건드리는 잘못
    SAVE += "UPDATE alert.alerts SET status = 'NEW', assignee_id = NULL WHERE status = 'ACK';"
sys.exit(subprocess.run([os.environ["FAKE_PG_BIN"] + "/psql", "-v", "ON_ERROR_STOP=1", "-q", "-U", "zerolog", "-d", "zerolog",
                         "-v", "m=" + json.dumps(m)], input=SAVE, text=True).returncode)
K
chmod +x "${FAKE}/bin/aws" "${FAKE}/bin/kubectl" "${FAKE}/base/kubectl"
export PATH="${FAKE}/bin:${PATH}" FAKE_PG_BIN="${PG_BIN}" DRAIN_TRIES=2 DRAIN_SLEEP=0 ES_LOCAL_PORT="${ES_LOCAL_PORT:-19213}"
export VIA=detection WAIT=4 SETTLE=0 PGOPTIONS="-c client_min_messages=warning"

# G-03의 초기화 파일로 새 DB를 만든다. 비밀번호는 시험용 아무 값이다.
start_db() { # <이름> <포트>
  "${AS[@]}" "${PG_BIN}/initdb" -D "${FAKE}/$1" -U zerolog -E UTF8 --locale=C --auth=trust >/dev/null
  "${AS[@]}" "${PG_BIN}/pg_ctl" -D "${FAKE}/$1" -w -l "${FAKE}/$1.log" -o "-p $2 -k ${FAKE} -c listen_addresses=''" start >/dev/null
  export PGHOST="${FAKE}" PGPORT="$2"
  "${PG_BIN}/createdb" -U zerolog zerolog
  local f
  for f in "${INIT}"/*; do
    case "$f" in
      *.sql) "${PG_BIN}/psql" -v ON_ERROR_STOP=1 -q -U zerolog -d zerolog -f "$f" >/dev/null ;;
      *.sh) env PATH="${PG_BIN}:${PATH}" POSTGRES_USER=zerolog POSTGRES_DB=zerolog AUTH_DB_PASSWORD=t DETECT_DB_PASSWORD=t \
        NIFI_DB_PASSWORD=t ALERT_DB_PASSWORD=t REPORT_DB_PASSWORD=t ML_EXPORT_DB_PASSWORD=t bash "$f" >/dev/null ;;
    esac
  done
}
sql() { "${PG_BIN}/psql" -v ON_ERROR_STOP=1 -q -At -U zerolog -d zerolog -c "$1"; }
is() { [ "$(sql "$1")" = "$2" ]; }
continuity() { bash "${ROOT}/scripts/verify/verify_open_alerts_continuity.sh" "$@"; }
STATUSES="SELECT string_agg(status || n, ' ' ORDER BY status) FROM (SELECT status, count(*) AS n FROM alert.alerts GROUP BY status) x"

echo "--- 어제 저녁: 시험 알림 4건 → 백업"
start_db yesterday 54391
echo '{"offset": 10, "ingress": true, "replicas": {}, "pg": {}, "es": {"events-2026.12.29": {"a": {"message": "가"}}}}' > "${FAKE}/state.json"
check "시험 알림 준비" continuity prepare
check "  두 번 돌려도 4건" continuity prepare
check "  NEW 1 · ACK 1 · CLOSED 2" is "${STATUSES}" "ACK1 CLOSED2 NEW1"
check "백업" bash "${ROOT}/scripts/backup/02_backup_before_teardown.sh"

echo "--- 오늘 아침: 새 DB → 복원"
start_db today 54392
echo '{"offset": 0, "ingress": true, "replicas": {"detect-job": 0, "alert-writer": 0}, "pg": {}, "es": {}}' > "${FAKE}/state.json"
check "복원 전에는 어제 알림이 없다" no continuity check
check "복원" env DETECT_REPLICAS=0 bash "${ROOT}/scripts/restore/04_restore_from_zero.sh"
check "어제의 알림 4건이 그대로" continuity check

echo "--- 같은 규칙 · 같은 대상의 이벤트 1건"
check "새 알림 1건(NEW) · 어제 알림은 그대로" continuity event
check "  NEW 2 · ACK 1 · CLOSED 2" is "${STATUSES}" "ACK1 CLOSED2 NEW2"
check "  번호가 겹치지 않는다" is "SELECT count(DISTINCT id) = 5 AND max(id) > 4 FROM alert.alerts" t

echo "--- 만드는 쪽을 깨면 실패한다"
check "알림이 저장되지 않으면 실패" no env BREAK=writer bash "${ROOT}/scripts/verify/verify_open_alerts_continuity.sh" event
check "어제 알림의 상태가 바뀌면 실패" no env BREAK=reopen bash "${ROOT}/scripts/verify/verify_open_alerts_continuity.sh" event
sql "DELETE FROM alert.alert_history WHERE alert_id IN (SELECT id FROM alert.alerts WHERE status = 'CLOSED')"
check "이력이 사라지면 실패" no continuity check
exit "${BAD}"
