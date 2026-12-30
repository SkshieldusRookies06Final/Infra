#!/usr/bin/env bash
# test_ops_restore_counts_match_backup · test_ops_restore_mismatch_blocks_open
# 백업 스크립트가 만든 것을 그대로 복원한다. 가짜 aws · kubectl로 돌리므로 실제 계정에 닿지 않는다.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FAKE="$(mktemp -d)"
export FAKE
trap 'rm -rf "${FAKE:?}"' EXIT
mkdir -p "${FAKE}/bin"
for c in aws kubectl; do cp "${ROOT}/scripts/backup/fake_env.py" "${FAKE}/bin/${c}"; chmod +x "${FAKE}/bin/${c}"; done
export PATH="${FAKE}/bin:${PATH}" DRAIN_TRIES=2 DRAIN_SLEEP=0 ES_LOCAL_PORT="${ES_LOCAL_PORT:-19212}"
BAD=0
check() { if "${@:2}"; then echo "PASS $1"; else echo "FAIL $1"; cat "${FAKE}/out"; BAD=1; fi; }
no() { ! "$@"; }

cat > "${FAKE}/evening.json" <<'J'
{"offset": 10, "ingress": true, "replicas": {}, "pg": {
  "alert.alerts": [["1", "NEW"], ["2", "ACK"], ["3", "CLOSED"], ["4", "CLOSED"]], "detect.detect_rules": [["R-001", "x"]], "enrich.assets": []},
 "es": {"events-2026.12.28": {"a": {"message": "가"}, "b": {}}, "events-2026.12.29": {"c": {}}}}
J
# 새로 만든 아침 환경: 알림 · 이벤트 없음, 오늘 초기화 파일이 자산 한 건을 넣었다
cat > "${FAKE}/morning.json" <<'J'
{"offset": 0, "ingress": true, "replicas": {"detect-job": 0, "alert-writer": 0}, "pg": {
  "alert.alerts": [], "detect.detect_rules": [["R-001", "x"]], "enrich.assets": [["1", "오늘"]]}, "es": {}}
J
morning() { cp "${FAKE}/morning.json" "${FAKE}/state.json"; }
restore() { bash "${ROOT}/scripts/restore/04_restore_from_zero.sh" > "${FAKE}/out" 2>&1; }
is() { python3 -c 'import json, os, sys; s = json.load(open(os.environ["FAKE"] + "/state.json")); sys.exit(not eval(sys.argv[1]))' "$1"; }
CLOSED='s["ingress"] is False and s["replicas"] == {"detect-job": 0, "alert-writer": 0}'
UNTOUCHED='s["pg"]["alert.alerts"] == [] and s["es"] == {} and s["replicas"] == {"detect-job": 0, "alert-writer": 0}'

cp "${FAKE}/evening.json" "${FAKE}/state.json"
bash "${ROOT}/scripts/backup/02_backup_before_teardown.sh" > "${FAKE}/out" 2>&1 || { cat "${FAKE}/out"; exit 1; }

echo "--- test_ops_restore_counts_match_backup"
morning
check "복원 성공" restore
check "알림 상태 그대로" is '[r[1] for r in s["pg"]["alert.alerts"]] == ["NEW", "ACK", "CLOSED", "CLOSED"]'
check "이벤트 3건" is 'sum(len(d) for d in s["es"].values()) == 3'
check "오늘 넣은 자산이 남는다" is 's["pg"]["enrich.assets"] == [["1", "오늘"]]'
check "두 작업 시작 · 화면 유지" is 's["ingress"] and s["replicas"] == {"detect-job": 1, "alert-writer": 1}'

echo "--- test_ops_restore_mismatch_blocks_open"
for b in pg_lost es_lost; do
  morning
  export BREAK="${b}"
  check "건수가 다르면 실패: ${b}" no restore
  check "  화면을 내리고 두 작업 0개" is "${CLOSED}"
done

echo "--- 그 밖의 실패"
for b in pg_restore psql template es_reject; do
  morning
  export BREAK="${b}"
  check "실패로 끝난다: ${b}" no restore
  check "  두 작업 0개" is 's["replicas"] == {"detect-job": 0, "alert-writer": 0}'
done
unset BREAK
morning
export CONTEXT="minikube"
check "다른 클러스터면 건드리지 않는다" no restore
unset CONTEXT
check "  그대로" is "${UNTOUCHED}"
cp "${FAKE}/evening.json" "${FAKE}/state.json"
check "이미 알림이 있으면 복원하지 않는다" no restore
RESUME=1 check "RESUME=1이면 다시 넣는다" restore
morning
D="$(find "${FAKE}/s3" -name zerolog.dump)"
cp "${D}" "${FAKE}/keep"; echo x >> "${D}"
check "백업 파일이 바뀌었으면 멈춘다" no restore
check "  그대로" is "${UNTOUCHED}"
cp "${FAKE}/keep" "${D}"
rm "${FAKE}/s3/zerolog-backup-ap-northeast-2/snapshots/latest.json"
check "백업이 없으면 멈춘다" no restore
FIRST_RUN=1 check "FIRST_RUN=1이면 시작한다" restore
exit "${BAD}"
