#!/usr/bin/env bash
set -euo pipefail

REGION="${AWS_REGION:-ap-northeast-2}"
BACKUP_BUCKET="${BACKUP_BUCKET:-zerolog-backup-ap-northeast-2}"
NAMESPACE="${ZEROLOG_NAMESPACE:-zerolog}"
ES_POD="${ES_POD:-elasticsearch-0}"
PG_POD="${PG_POD:-postgres-0}"
PG_USER="${PG_USER:-zerolog}"
PG_DB="${PG_DB:-zerolog}"
TS="$(date -u +%Y%m%dT%H%M%SZ)"
INFRA_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK_DIR="$(mktemp -d "/tmp/zerolog_backup_${TS}_XXXXXX")"
SNAP_PREFIX="snapshots/${TS}"

cleanup() {
  rm -rf "${WORK_DIR}"
}
trap cleanup EXIT

abort_backup() {
  echo "[ERROR][BACKUP_ABORT] $1" >&2
  exit 1
}

echo "=== [1/4] S3 백업 버킷 보안 및 접근 검증 (${BACKUP_BUCKET}) ==="
aws s3api head-bucket --bucket "${BACKUP_BUCKET}" --region "${REGION}" >/dev/null 2>&1 \
  || abort_backup "S3 백업 버킷(${BACKUP_BUCKET})에 접근할 수 없습니다."

PAB_JSON="$(aws s3api get-public-access-block --bucket "${BACKUP_BUCKET}" --region "${REGION}" --output json 2>/dev/null)" \
  || abort_backup "S3 버킷 PublicAccessBlock 조회 실패"

python3 -c '
import json, sys
cfg = json.loads(sys.argv[1]).get("PublicAccessBlockConfiguration", {})
keys = ["BlockPublicAcls", "IgnorePublicAcls", "BlockPublicPolicy", "RestrictPublicBuckets"]
if not all(cfg.get(k) is True for k in keys):
    sys.exit(1)
' "${PAB_JSON}" || abort_backup "S3 버킷 퍼블릭 액세스 차단 4개 항목이 모두 true가 아닙니다."

echo "=== [2/4] PostgreSQL 덤프 및 테이블 행 수 추출 ==="
if [ "${BACKUP_INJECT_FAILURE:-}" = "pg_dump" ]; then
  abort_backup "강제 주입된 PostgreSQL 덤프 실패(BACKUP_INJECT_FAILURE=pg_dump)"
fi

PG_DUMP_FILE="${WORK_DIR}/postgres.sql.gz"
if [ -n "${PGHOST:-}" ]; then
  pg_dump -h "${PGHOST}" -p "${PGPORT:-5432}" -U "${PG_USER}" -d "${PG_DB}" | gzip -c > "${PG_DUMP_FILE}" \
    || abort_backup "pg_dump 실행 실패"
  PG_COUNTS_RAW="$(psql -h "${PGHOST}" -p "${PGPORT:-5432}" -U "${PG_USER}" -d "${PG_DB}" -At -F ':' \
    -c "SELECT status, count(*) FROM alert.alerts GROUP BY status ORDER BY status;" 2>/dev/null || echo "")"
else
  kubectl exec -n "${NAMESPACE}" "${PG_POD}" -- pg_dump -U "${PG_USER}" -d "${PG_DB}" | gzip -c > "${PG_DUMP_FILE}" \
    || abort_backup "kubectl exec pg_dump 실패"
  PG_COUNTS_RAW="$(kubectl exec -n "${NAMESPACE}" "${PG_POD}" -- \
    psql -U "${PG_USER}" -d "${PG_DB}" -At -F ':' \
    -c "SELECT status, count(*) FROM alert.alerts GROUP BY status ORDER BY status;" 2>/dev/null || echo "")"
fi

gzip -t "${PG_DUMP_FILE}" >/dev/null 2>&1 || abort_backup "postgres.sql.gz 무결성 검증 실패"

echo "=== [3/4] Elasticsearch 색인 문서 추출 및 문서 수 집계 ==="
if [ "${BACKUP_INJECT_FAILURE:-}" = "es_snapshot" ]; then
  abort_backup "강제 주입된 Elasticsearch 스냅샷 실패(BACKUP_INJECT_FAILURE=es_snapshot)"
fi

ES_DUMP_FILE="${WORK_DIR}/es_snapshot.ndjson.gz"
if [ -n "${ES_URL:-}" ]; then
  ES_COUNT_JSON="$(curl -fsS "${ES_URL}/_cat/count?format=json")" || abort_backup "Elasticsearch _cat/count 조회 실패"
  ES_FETCH_PREFIX=""
  ES_BASE_URL="${ES_URL}"
else
  ES_COUNT_JSON="$(kubectl exec -n "${NAMESPACE}" "${ES_POD}" -- curl -fsS "http://localhost:9200/_cat/count?format=json")" \
    || abort_backup "kubectl exec Elasticsearch _cat/count 실패"
  ES_FETCH_PREFIX="kubectl exec -n ${NAMESPACE} ${ES_POD} --"
  ES_BASE_URL="http://localhost:9200"
fi

# 10,000건 이상 전체 문서 scroll 추출 (NDJSON gzip)
python3 - <<'PY_SCROLL' "${ES_BASE_URL}" "${ES_DUMP_FILE}" "${ES_FETCH_PREFIX}" || abort_backup "Elasticsearch scroll 문서 추출 실패"
import gzip, json, shlex, subprocess, sys

base_url, out_path, exec_prefix = sys.argv[1:4]
prefix_cmd = shlex.split(exec_prefix) if exec_prefix else []

def es_call(method, path, body=None):
    cmd = prefix_cmd + ["curl", "-fsS", "-X", method, f"{base_url}{path}", "-H", "Content-Type: application/json"]
    if body is not None:
        cmd += ["-d", json.dumps(body)]
    return json.loads(subprocess.check_output(cmd, text=True))

resp = es_call("POST", "/_search?scroll=2m&size=1000", {"query": {"match_all": {}}})
scroll_id = resp.get("_scroll_id")
try:
    with gzip.open(out_path, "wt", encoding="utf-8") as gz:
        while True:
            hits = resp.get("hits", {}).get("hits", [])
            if not hits:
                break
            for h in hits:
                gz.write(json.dumps(h, ensure_ascii=False) + "
")
            resp = es_call("POST", "/_search/scroll", {"scroll": "2m", "scroll_id": scroll_id})
            scroll_id = resp.get("_scroll_id", scroll_id)
finally:
    if scroll_id:
        try:
            es_call("DELETE", "/_search/scroll", {"scroll_id": [scroll_id]})
        except Exception:
            pass
PY_SCROLL

gzip -t "${ES_DUMP_FILE}" >/dev/null 2>&1 || abort_backup "es_snapshot.ndjson.gz 무결성 검증 실패"

MANIFEST_FILE="${WORK_DIR}/backup_manifest.json"
python3 - << 'PY' "${TS}" "${BACKUP_BUCKET}" "${SNAP_PREFIX}" "${PG_DUMP_FILE}" "${ES_DUMP_FILE}" "${ES_COUNT_JSON}" "${PG_COUNTS_RAW}" "${MANIFEST_FILE}"
import hashlib, json, os, sys

ts, bucket, prefix, pg_path, es_path, es_json_str, pg_raw, out_path = sys.argv[1:]

def sha256_of(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()

es_arr = json.loads(es_json_str)
es_doc_count = int(es_arr[0]["count"]) if es_arr else 0

alerts_by_status = {}
for line in pg_raw.strip().splitlines():
    if ":" in line:
        st, cnt = line.split(":", 1)
        alerts_by_status[st.strip()] = int(cnt.strip())

manifest = {
    "backup_id": ts,
    "bucket": bucket,
    "prefix": prefix,
    "redis_backed_up": False,
    "counts": {
        "es_doc_count": es_doc_count,
        "pg_alert_count": sum(alerts_by_status.values()),
        "pg_alerts_by_status": alerts_by_status,
    },
    "artifacts": {
        "postgres": {
            "key": f"{prefix}/postgres.sql.gz",
            "bytes": os.path.getsize(pg_path),
            "sha256": sha256_of(pg_path),
        },
        "elasticsearch": {
            "key": f"{prefix}/es_snapshot.ndjson.gz",
            "bytes": os.path.getsize(es_path),
            "sha256": sha256_of(es_path),
        },
    },
}

with open(out_path, "w", encoding="utf-8") as f:
    json.dump(manifest, f, indent=2, ensure_ascii=False)
PY

echo "=== [4/4] S3 암호화 업로드 및 원격 객체 크기 검증 ==="
if [ "${BACKUP_INJECT_FAILURE:-}" = "s3_upload" ]; then
  abort_backup "강제 주입된 S3 업로드 실패(BACKUP_INJECT_FAILURE=s3_upload)"
fi

for fname in postgres.sql.gz es_snapshot.ndjson.gz backup_manifest.json; do
  SRC="${WORK_DIR}/${fname}"
  DST_KEY="${SNAP_PREFIX}/${fname}"
  aws s3 cp "${SRC}" "s3://${BACKUP_BUCKET}/${DST_KEY}" --sse AES256 --region "${REGION}" >/dev/null \
    || abort_backup "S3 업로드 실패: ${DST_KEY}"

  LOCAL_SIZE="$(wc -c < "${SRC}" | tr -d ' ')"
  REMOTE_SIZE="$(aws s3api head-object --bucket "${BACKUP_BUCKET}" --key "${DST_KEY}" --region "${REGION}" \
    --query 'ContentLength' --output text 2>/dev/null || echo "-1")"
  [ "${LOCAL_SIZE}" = "${REMOTE_SIZE}" ] \
    || abort_backup "S3 업로드 크기 불일치(${DST_KEY}): local=${LOCAL_SIZE}, remote=${REMOTE_SIZE}"
done

aws s3 cp "${MANIFEST_FILE}" "s3://${BACKUP_BUCKET}/snapshots/latest.json" --sse AES256 --region "${REGION}" >/dev/null \
  || abort_backup "latest.json 갱신 실패"

echo "[OK] S3 백업 및 무결성 검증 완료: s3://${BACKUP_BUCKET}/${SNAP_PREFIX}/"
