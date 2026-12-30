#!/usr/bin/env bash
set -euo pipefail

INFRA_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP_DIR="$(mktemp -d /tmp/test_g10_t003_XXXXXX)"
MOCK_BIN="${TMP_DIR}/bin"
DB_STATE="${TMP_DIR}/alerts.json"
mkdir -p "${MOCK_BIN}"

trap 'rm -rf "${TMP_DIR}"' EXIT

# 전날 백업에서 복원된 초기 DB 상태: NEW 1건, ACK 1건, CLOSED 2건
cat << 'JSON' > "${DB_STATE}"
[
  {"detection_id": "det-prev-new-01", "rule_id": "R-001", "target": "10.0.1.10", "status": "NEW"},
  {"detection_id": "det-prev-ack-01", "rule_id": "R-002", "target": "10.0.1.11", "status": "ACK"},
  {"detection_id": "det-prev-cls-01", "rule_id": "R-003", "target": "10.0.1.12", "status": "CLOSED"},
  {"detection_id": "det-prev-cls-02", "rule_id": "R-004", "target": "10.0.1.13", "status": "CLOSED"}
]
JSON

# Mock kubectl (SQLite/JSON 기반 PostgreSQL alerts 고유 제약 및 상태 전이 시뮬레이션)
cat << 'MOCK' > "${MOCK_BIN}/kubectl"
#!/usr/bin/env python3
import json, sys

args = " ".join(sys.argv[1:])
db_path = __import__("os").environ["MOCK_DB_STATE"]
rows = json.load(open(db_path, encoding="utf-8"))

if "GROUP BY status" in args:
    counts = {}
    for r in rows:
        counts[r["status"]] = counts.get(r["status"], 0) + 1
    for st in sorted(counts):
        print(f"{st}:{counts[st]}")
elif "HAVING count(*) > 1" in args:
    seen = set()
    dups = 0
    for r in rows:
        if r["detection_id"] in seen:
            dups += 1
        seen.add(r["detection_id"])
    print(dups)
elif "INSERT_EVENT:" in args:
    payload = args.split("INSERT_EVENT:", 1)[1].strip()
    det_id, rule_id, target = payload.split("|")
    if not any(r["detection_id"] == det_id for r in rows):
        rows.append({"detection_id": det_id, "rule_id": rule_id, "target": target, "status": "NEW"})
        json.dump(rows, open(db_path, "w", encoding="utf-8"), indent=2)
elif "TRANSITION:" in args:
    payload = args.split("TRANSITION:", 1)[1].strip()
    det_id, next_st = payload.split("|")
    for r in rows:
        if r["detection_id"] == det_id:
            if r["status"] == "CLOSED":
                sys.exit("Cannot transition CLOSED alert")
            r["status"] = next_st
    json.dump(rows, open(db_path, "w", encoding="utf-8"), indent=2)
MOCK

# Mock curl (/api/alerts?status=NEW,ACK 응답)
cat << 'MOCK' > "${MOCK_BIN}/curl"
#!/usr/bin/env python3
import json, os
rows = json.load(open(os.environ["MOCK_DB_STATE"], encoding="utf-8"))
open_rows = [r for r in rows if r["status"] in ("NEW", "ACK")]
print(json.dumps({"items": open_rows}))
MOCK

chmod +x "${MOCK_BIN}/kubectl" "${MOCK_BIN}/curl"
export PATH="${MOCK_BIN}:${PATH}"
export MOCK_DB_STATE="${DB_STATE}"

echo "--- [Test 1] 복원 직후 미종결(NEW 1 · ACK 1) 및 종결(CLOSED 2) 상태 보존 검증 ---"
ALB_DNS="soc.example.internal" ANALYST_JWT="dummy-jwt" \
  EXPECTED_NEW=1 EXPECTED_ACK=1 EXPECTED_CLOSED=2 \
  bash "${INFRA_ROOT}/scripts/verify/verify_open_alerts_continuity.sh"

echo "--- [Test 2] 재수집 중복 detection_id 유입 시 중복 생성 차단 검증 ---"
kubectl exec -n zerolog postgres-0 -- psql -c "INSERT_EVENT:det-prev-new-01|R-001|10.0.1.10"
ALB_DNS="soc.example.internal" ANALYST_JWT="dummy-jwt" \
  EXPECTED_NEW=1 EXPECTED_ACK=1 EXPECTED_CLOSED=2 \
  bash "${INFRA_ROOT}/scripts/verify/verify_open_alerts_continuity.sh"
echo "[PASS] 동일 detection_id 재유입 시 중복 생성 0건 확인"

echo "--- [Test 3] 동일 규칙·대상 신규 이벤트 1건 유입 시 새 NEW 알림 1건 추가 및 기존 상태 유지 ---"
kubectl exec -n zerolog postgres-0 -- psql -c "INSERT_EVENT:det-today-new-01|R-001|10.0.1.10"
ALB_DNS="soc.example.internal" ANALYST_JWT="dummy-jwt" \
  EXPECTED_NEW=2 EXPECTED_ACK=1 EXPECTED_CLOSED=2 \
  bash "${INFRA_ROOT}/scripts/verify/verify_open_alerts_continuity.sh"

echo "--- [Test 4] 전날 미종결 알림(NEW -> ACK -> CLOSED) 후속 처리 전이 검증 ---"
kubectl exec -n zerolog postgres-0 -- psql -c "TRANSITION:det-prev-new-01|ACK"
kubectl exec -n zerolog postgres-0 -- psql -c "TRANSITION:det-prev-new-01|CLOSED"
ALB_DNS="soc.example.internal" ANALYST_JWT="dummy-jwt" \
  EXPECTED_NEW=1 EXPECTED_ACK=1 EXPECTED_CLOSED=3 \
  bash "${INFRA_ROOT}/scripts/verify/verify_open_alerts_continuity.sh"

echo "[ALL PASS] G10-T-003 test_ops_open_alerts_continue_after_restore 통과"
