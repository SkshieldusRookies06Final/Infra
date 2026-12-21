#!/usr/bin/env bash
set -euo pipefail

INFRA_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP_DIR="$(mktemp -d /tmp/test_g10_t002_XXXXXX)"
MOCK_BIN="${TMP_DIR}/bin"
MOCK_S3="${TMP_DIR}/s3/zerolog-backup-ap-northeast-2"
ACTION_LOG="${TMP_DIR}/k8s_actions.log"
mkdir -p "${MOCK_BIN}" "${MOCK_S3}/snapshots/20261216T040000Z"
: > "${ACTION_LOG}"

trap 'rm -rf "${TMP_DIR}"' EXIT

# 테스트용 S3 백업 아카이브 및 SHA-256 매니페스트 생성
PG_FILE="${MOCK_S3}/snapshots/20261216T040000Z/postgres.sql.gz"
ES_FILE="${MOCK_S3}/snapshots/20261216T040000Z/es_snapshot.ndjson.gz"

printf "INSERT INTO alerts VALUES (1,'NEW'),(2,'ACK'),(3,'CLOSED'),(4,'CLOSED');\n" | gzip -c > "${PG_FILE}"
printf '{"hits":{"hits":[{"_index":"zerolog-events","_id":"1","_source":{"event_id":"e1"}}]}}\n' | gzip -c > "${ES_FILE}"

python3 - << 'PY' "${PG_FILE}" "${ES_FILE}" "${MOCK_S3}/snapshots/latest.json"
import hashlib, json, os, sys

def sha(p):
    return hashlib.sha256(open(p, "rb").read()).hexdigest()

manifest = {
    "backup_id": "20261216T040000Z",
    "bucket": "zerolog-backup-ap-northeast-2",
    "prefix": "snapshots/20261216T040000Z",
    "redis_backed_up": False,
    "counts": {"es_doc_count": 120, "pg_alert_count": 4},
    "artifacts": {
        "postgres": {"key": "snapshots/20261216T040000Z/postgres.sql.gz", "bytes": os.path.getsize(sys.argv[1]), "sha256": sha(sys.argv[1])},
        "elasticsearch": {"key": "snapshots/20261216T040000Z/es_snapshot.ndjson.gz", "bytes": os.path.getsize(sys.argv[2]), "sha256": sha(sys.argv[2])},
    },
}
json.dump(manifest, open(sys.argv[3], "w", encoding="utf-8"), indent=2)
PY

# Mock aws & kubectl
cat << 'MOCK' > "${MOCK_BIN}/aws"
#!/usr/bin/env bash
set -euo pipefail
if [ "$1" = "s3" ] && [ "$2" = "cp" ]; then
  SRC="${3#s3://zerolog-backup-ap-northeast-2/}"
  DST="$4"
  cp -f "${MOCK_S3_ROOT}/${SRC}" "${DST}"
fi
MOCK

cat << 'MOCK' > "${MOCK_BIN}/kubectl"
#!/usr/bin/env bash
set -euo pipefail
if [ "$1" = "scale" ]; then
  echo "kubectl $*" >> "${MOCK_ACTION_LOG}"
  exit 0
elif [ "$1" = "apply" ]; then
  echo "kubectl $*" >> "${MOCK_ACTION_LOG}"
  exit 0
elif [ "$1" = "exec" ]; then
  CMD="$*"
  if [[ "${CMD}" == *"_cat/count"* ]]; then
    CNT="${MOCK_ACTUAL_ES:-120}"
    echo "[{\"count\":\"${CNT}\"}]"
  elif [[ "${CMD}" == *"SELECT count(*) FROM alert.alerts"* ]]; then
    echo "${MOCK_ACTUAL_PG:-4}"
  fi
fi
MOCK

chmod +x "${MOCK_BIN}/aws" "${MOCK_BIN}/kubectl"
export PATH="${MOCK_BIN}:${PATH}"
export MOCK_S3_ROOT="${MOCK_S3}"
export MOCK_ACTION_LOG="${ACTION_LOG}"

echo "--- [Test 1] 건수 일치 시 스케일업 및 Ingress 개방 (test_ops_restore_counts_match_backup) ---"
MOCK_ACTUAL_ES=120 MOCK_ACTUAL_PG=4 "${INFRA_ROOT}/scripts/restore/04_restore_from_zero.sh"

grep -Fq "scale deployment nifi-normalizer -n zerolog --replicas=1" "${ACTION_LOG}"
grep -Fq "scale deployment detect-engine -n zerolog --replicas=1" "${ACTION_LOG}"
grep -Fq "scale deployment alert-processor -n zerolog --replicas=1" "${ACTION_LOG}"
grep -Fq "apply -f ${INFRA_ROOT}/k8s/zerolog/02-gateway-ingress.yaml" "${ACTION_LOG}"
echo "[PASS] 건수 일치 시 파이프라인 3종 스케일업 및 Gateway Ingress 개방 확인"

echo "--- [Test 2] 건수 불일치 시 개방 차단 (test_ops_restore_mismatch_blocks_open) ---"
: > "${ACTION_LOG}"
if MOCK_ACTUAL_ES=119 MOCK_ACTUAL_PG=4 "${INFRA_ROOT}/scripts/restore/04_restore_from_zero.sh" >/dev/null 2>&1; then
  echo "[FAIL] ES 건수 불일치에도 복원 스크립트가 성공(exit 0)했습니다." >&2
  exit 1
fi

: > "${ACTION_LOG}"
if MOCK_ACTUAL_ES=120 MOCK_ACTUAL_PG=3 "${INFRA_ROOT}/scripts/restore/04_restore_from_zero.sh" >/dev/null 2>&1; then
  echo "[FAIL] PG 건수 불일치에도 복원 스크립트가 성공(exit 0)했습니다." >&2
  exit 1
fi

if grep -Eq "replicas=1|apply -f" "${ACTION_LOG}"; then
  echo "[FAIL] 건수 불일치 상태에서 스케일업 또는 Ingress 개방이 호출되었습니다:" >&2
  cat "${ACTION_LOG}" >&2
  exit 1
fi
echo "[PASS] ES/PG 건수 불일치 시 잡 스케일업(replicas=1) 및 Ingress 개방 0건 차단 확인"

echo "--- [Test 3] k8s 초기 replicas=0 매니페스트 검증 ---"
[ "$(grep -c "replicas: 0" "${INFRA_ROOT}/k8s/zerolog/01-pipeline-deployments.yaml")" -eq 3 ]
echo "[PASS] k8s 파이프라인 초기 replicas=0 검증 완료"
echo "[ALL PASS] G10-T-002 수용 기준 2종 통과"
