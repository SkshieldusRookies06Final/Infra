#!/usr/bin/env bash
set -euo pipefail

INFRA_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP_DIR="$(mktemp -d /tmp/test_g10_t001_XXXXXX)"
MOCK_BIN="${TMP_DIR}/bin"
MOCK_S3="${TMP_DIR}/s3/zerolog-backup-ap-northeast-2"
DESTROY_LOG="${TMP_DIR}/destructive_calls.log"
mkdir -p "${MOCK_BIN}" "${MOCK_S3}"
: > "${DESTROY_LOG}"

trap 'rm -rf "${TMP_DIR}"' EXIT

# Mock aws CLI
cat << 'MOCK' > "${MOCK_BIN}/aws"
#!/usr/bin/env bash
set -euo pipefail
S3_ROOT="${MOCK_S3_ROOT}"
LOG="${MOCK_DESTROY_LOG}"

if [ "$1" = "s3api" ] && [ "$2" = "head-bucket" ]; then
  [ -d "${S3_ROOT}" ] && exit 0 || exit 1
elif [ "$1" = "s3api" ] && [ "$2" = "get-public-access-block" ]; then
  echo '{"PublicAccessBlockConfiguration":{"BlockPublicAcls":true,"IgnorePublicAcls":true,"BlockPublicPolicy":true,"RestrictPublicBuckets":true}}'
  exit 0
elif [ "$1" = "s3" ] && [ "$2" = "cp" ]; then
  SRC="$3"
  DST="${4#s3://zerolog-backup-ap-northeast-2/}"
  mkdir -p "$(dirname "${S3_ROOT}/${DST}")"
  cp -f "${SRC}" "${S3_ROOT}/${DST}"
  exit 0
elif [ "$1" = "s3api" ] && [ "$2" = "head-object" ]; then
  KEY=""
  while [ $# -gt 0 ]; do
    [ "$1" = "--key" ] && KEY="$2"
    shift
  done
  [ -f "${S3_ROOT}/${KEY}" ] && wc -c < "${S3_ROOT}/${KEY}" | tr -d ' ' && exit 0
  exit 1
elif [ "$1" = "s3" ] && [ "$2" = "rb" ]; then
  echo "aws s3 rb $*" >> "${LOG}"
  exit 0
elif [ "$1" = "elbv2" ]; then
  echo "0"
  exit 0
fi
exit 0
MOCK

# Mock kubectl, terraform, pkill
cat << 'MOCK' > "${MOCK_BIN}/kubectl"
#!/usr/bin/env bash
set -euo pipefail
LOG="${MOCK_DESTROY_LOG}"
if [ "$1" = "delete" ]; then
  echo "kubectl $*" >> "${LOG}"
  exit 0
fi
CMD_STR="$*"
if [[ "${CMD_STR}" == *"pg_dump"* ]]; then
  echo "-- PostgreSQL mock dump"
  echo "INSERT INTO alerts VALUES (1, 'NEW'), (2, 'ACK'), (3, 'CLOSED'), (4, 'CLOSED');"
elif [[ "${CMD_STR}" == *"psql"* ]]; then
  printf "ACK:1\nCLOSED:2\nNEW:1\n"
elif [[ "${CMD_STR}" == *"_cat/count"* ]]; then
  echo '[{"epoch":"1765850000","timestamp":"00:00:00","count":"120"}]'
elif [[ "${CMD_STR}" == *"_search"* ]]; then
  echo '{"hits":{"total":{"value":120},"hits":[]}}'
fi
MOCK

cat << 'MOCK' > "${MOCK_BIN}/terraform"
#!/usr/bin/env bash
echo "terraform $*" >> "${MOCK_DESTROY_LOG}"
exit 0
MOCK

cat << 'MOCK' > "${MOCK_BIN}/pkill"
#!/usr/bin/env bash
exit 0
MOCK

chmod +x "${MOCK_BIN}/aws" "${MOCK_BIN}/kubectl" "${MOCK_BIN}/terraform" "${MOCK_BIN}/pkill"

export PATH="${MOCK_BIN}:${PATH}"
export MOCK_S3_ROOT="${MOCK_S3}"
export MOCK_DESTROY_LOG="${DESTROY_LOG}"

echo "--- [Test 1] 정상 백업 실행 및 S3 업로드 · 매니페스트 검증 ---"
"${INFRA_ROOT}/scripts/backup/02_backup_before_teardown.sh"
[ -f "${MOCK_S3}/snapshots/latest.json" ]
python3 - << 'PY' "${MOCK_S3}/snapshots/latest.json"
import json, sys
m = json.load(open(sys.argv[1], encoding="utf-8"))
assert m["redis_backed_up"] is False
assert m["counts"]["es_doc_count"] == 120
assert m["counts"]["pg_alert_count"] == 4
print("[PASS] latest.json manifest verified:", m["counts"])
PY

echo "--- [Test 2] 백업 강제 실패 시 해체 차단 및 기존 환경 보존 (test_ops_backup_failure_keeps_environment) ---"
for fail_mode in s3_upload pg_dump es_snapshot; do
  if BACKUP_INJECT_FAILURE="${fail_mode}" "${INFRA_ROOT}/scripts/teardown/03_teardown_to_zero.sh" >/dev/null 2>&1; then
    echo "[FAIL] 백업 실패(${fail_mode})에도 종료 스크립트가 성공(exit 0)했습니다." >&2
    exit 1
  fi
done

if [ -s "${DESTROY_LOG}" ]; then
  echo "[FAIL] 백업 실패 후 파괴 명령이 호출되었습니다:" >&2
  cat "${DESTROY_LOG}" >&2
  exit 1
fi
echo "[PASS] 백업 실패(s3_upload/pg_dump/es_snapshot) 시 파괴 명령 0건 호출 확인"

echo "--- [Test 3] Terraform S3 백업 버킷 보안 설정 검증 ---"
TF_MAIN="${INFRA_ROOT}/terraform/backup-s3/main.tf"
for pattern in \
  'resource "aws_s3_bucket_public_access_block"' \
  'block_public_acls       = true' \
  'block_public_policy     = true' \
  'ignore_public_acls      = true' \
  'restrict_public_buckets = true' \
  'sse_algorithm = "AES256"' \
  'DenyInsecureTransport' \
  'prevent_destroy = true'; do
  grep -Fq "${pattern}" "${TF_MAIN}" || { echo "[FAIL] 누락된 보안 설정: ${pattern}" >&2; exit 1; }
done
echo "[PASS] Terraform S3 보안 및 삭제 보호 설정 검증 완료"
echo "[ALL PASS] G10-T-001 test_ops_backup_failure_keeps_environment 통과"
