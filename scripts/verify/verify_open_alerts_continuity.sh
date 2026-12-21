#!/usr/bin/env bash
set -euo pipefail

NAMESPACE="${ZEROLOG_NAMESPACE:-zerolog}"
PG_POD="${PG_POD:-postgres-0}"
PG_USER="${PG_USER:-zerolog}"
PG_DB="${PG_DB:-zerolog}"
ALB_DNS="${ALB_DNS:-}"
ANALYST_JWT="${ANALYST_JWT:-}"

EXPECTED_NEW="${EXPECTED_NEW:-1}"
EXPECTED_ACK="${EXPECTED_ACK:-1}"
EXPECTED_CLOSED="${EXPECTED_CLOSED:-2}"

run_psql() {
  local sql="$1"
  if [ -n "${PGHOST:-}" ]; then
    psql -v ON_ERROR_STOP=1 -h "${PGHOST}" -p "${PGPORT:-5432}" -U "${PG_USER}" -d "${PG_DB}" -At -F ':' -c "${sql}"
  else
    kubectl exec -n "${NAMESPACE}" "${PG_POD}" -- psql -v ON_ERROR_STOP=1 -U "${PG_USER}" -d "${PG_DB}" -At -F ':' -c "${sql}"
  fi
}

echo "=== [1/3] 복원 직후 PostgreSQL 알림 상태별 건수 검증 (NEW=${EXPECTED_NEW}, ACK=${EXPECTED_ACK}, CLOSED=${EXPECTED_CLOSED}) ==="
STATUS_RAW="$(run_psql "SELECT status, count(*) FROM alert.alerts GROUP BY status ORDER BY status;")"

python3 - << 'PY' "${STATUS_RAW}" "${EXPECTED_NEW}" "${EXPECTED_ACK}" "${EXPECTED_CLOSED}"
import sys
raw, exp_new, exp_ack, exp_closed = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4])
counts = {"NEW": 0, "ACK": 0, "CLOSED": 0}
for line in raw.strip().splitlines():
    if ":" in line:
        st, cnt = line.split(":", 1)
        counts[st.strip()] = int(cnt.strip())

assert counts["NEW"] == exp_new, f"NEW mismatch: {counts['NEW']} != {exp_new}"
assert counts["ACK"] == exp_ack, f"ACK mismatch: {counts['ACK']} != {exp_ack}"
assert counts["CLOSED"] == exp_closed, f"CLOSED mismatch: {counts['CLOSED']} != {exp_closed}"
print("[PASS] PostgreSQL 알림 상태별 건수 일치:", counts)
PY

echo "=== [2/3] detection_id 고유 제약 기반 중복 생성 방지 검증 ==="
DUP_COUNT="$(run_psql "SELECT count(*) FROM (SELECT detection_id FROM alert.alerts GROUP BY detection_id HAVING count(*) > 1) d;" | tr -d '[:space:]')"
if [ "${DUP_COUNT}" != "0" ]; then
  echo "[ERROR] 중복 detection_id 알림이 ${DUP_COUNT}건 존재합니다." >&2
  exit 1
fi
echo "[PASS] 중복 detection_id 알림 0건 확인"

echo "=== [3/3] 관제 API 미종결 알림 조회 검증 (GET /api/alerts?status=NEW,ACK) ==="
if [ -n "${ALB_DNS}" ] && [ -n "${ANALYST_JWT}" ]; then
  API_RESP="$(curl -fsSk -H "Authorization: Bearer ${ANALYST_JWT}" "https://${ALB_DNS}/api/alerts?status=NEW,ACK")"
  python3 - << 'PY' "${API_RESP}" "${EXPECTED_NEW}" "${EXPECTED_ACK}"
import json, sys
data = json.loads(sys.argv[1])
items = data if isinstance(data, list) else data.get("items", data.get("alerts", []))
open_items = [x for x in items if x.get("status") in ("NEW", "ACK")]
expected_total = int(sys.argv[2]) + int(sys.argv[3])
assert len(open_items) == expected_total, f"API open alert count mismatch: {len(open_items)} != {expected_total}"
print(f"[PASS] 관제 API 미종결 알림 {len(open_items)}건 연속 조회 확인")
PY
else
  echo "[SKIP] ALB_DNS 또는 ANALYST_JWT 미설정으로 DB 검증만 수행"
fi

echo "[OK] G10-T-003 미종결 알림 연속성 및 중복 방지 검증 완료"
