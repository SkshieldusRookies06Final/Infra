#!/usr/bin/env bash
set -euo pipefail

REGION="${AWS_REGION:-ap-northeast-2}"
BACKUP_BUCKET="${BACKUP_BUCKET:-zerolog-backup-ap-northeast-2}"
MANIFEST_KEY="${MANIFEST_KEY:-snapshots/latest.json}"
NAMESPACE="${ZEROLOG_NAMESPACE:-zerolog}"
ES_POD="${ES_POD:-elasticsearch-0}"
PG_POD="${PG_POD:-postgres-0}"
PG_USER="${PG_USER:-zerolog}"
PG_DB="${PG_DB:-zerolog}"
TARGET_REPLICAS="${TARGET_REPLICAS:-1}"
PIPELINE_DEPLOYMENTS=(nifi-normalizer detect-engine alert-processor)

INFRA_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
INGRESS_MANIFEST="${INFRA_ROOT}/k8s/zerolog/02-gateway-ingress.yaml"
WORK_DIR="$(mktemp -d /tmp/zerolog_restore_XXXXXX)"

cleanup() {
  rm -rf "${WORK_DIR}"
}
trap cleanup EXIT

abort_restore() {
  echo "[ERROR][RESTORE_GATE_BLOCKED] $1" >&2
  exit 1
}

echo "=== [1/5] S3 최신 백업 매니페스트 및 아카이브 다운로드 ==="
MANIFEST_LOCAL="${WORK_DIR}/backup_manifest.json"
aws s3 cp "s3://${BACKUP_BUCKET}/${MANIFEST_KEY}" "${MANIFEST_LOCAL}" --region "${REGION}" >/dev/null \
  || abort_restore "S3 매니페스트(${MANIFEST_KEY}) 다운로드 실패"

read -r PG_KEY PG_SHA ES_KEY ES_SHA EXPECTED_ES EXPECTED_PG < <(
  python3 - << 'PY' "${MANIFEST_LOCAL}"
import json, sys
m = json.load(open(sys.argv[1], encoding="utf-8"))
pg = m["artifacts"]["postgres"]
es = m["artifacts"]["elasticsearch"]
c = m["counts"]
print(pg["key"], pg["sha256"], es["key"], es["sha256"], c["es_doc_count"], c["pg_alert_count"])
PY
)

PG_LOCAL="${WORK_DIR}/postgres.sql.gz"
ES_LOCAL="${WORK_DIR}/es_snapshot.ndjson.gz"

aws s3 cp "s3://${BACKUP_BUCKET}/${PG_KEY}" "${PG_LOCAL}" --region "${REGION}" >/dev/null \
  || abort_restore "PostgreSQL 백업본(${PG_KEY}) 다운로드 실패"
aws s3 cp "s3://${BACKUP_BUCKET}/${ES_KEY}" "${ES_LOCAL}" --region "${REGION}" >/dev/null \
  || abort_restore "Elasticsearch 백업본(${ES_KEY}) 다운로드 실패"

python3 - << 'PY' "${PG_LOCAL}" "${PG_SHA}" "${ES_LOCAL}" "${ES_SHA}"
import hashlib, sys

def check(path, expected):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    if h.hexdigest() != expected:
        sys.exit(f"SHA256 mismatch on {path}: {h.hexdigest()} != {expected}")

check(sys.argv[1], sys.argv[2])
check(sys.argv[3], sys.argv[4])
PY

echo "=== [2/5] 복원 전 파이프라인 잡 replicas=0 고정 및 Ingress 차단 유지 ==="
for dep in "${PIPELINE_DEPLOYMENTS[@]}"; do
  kubectl scale deployment "${dep}" -n "${NAMESPACE}" --replicas=0 >/dev/null 2>&1 || true
done

echo "=== [3/5] PostgreSQL 및 Elasticsearch 선복원 (Redis는 빈 캐시로 시작) ==="
if [ -n "${PGHOST:-}" ]; then
  gunzip -c "${PG_LOCAL}" | psql -v ON_ERROR_STOP=1 -h "${PGHOST}" -p "${PGPORT:-5432}" -U "${PG_USER}" -d "${PG_DB}" >/dev/null \
    || abort_restore "PostgreSQL 복원 실패"
else
  gunzip -c "${PG_LOCAL}" | kubectl exec -i -n "${NAMESPACE}" "${PG_POD}" -- psql -v ON_ERROR_STOP=1 -U "${PG_USER}" -d "${PG_DB}" >/dev/null \
    || abort_restore "kubectl exec PostgreSQL 복원 실패"
fi

ES_BULK_FILE="${WORK_DIR}/es_bulk.ndjson"
python3 - << 'PY' "${ES_LOCAL}" "${ES_BULK_FILE}"
import gzip, json, sys

with gzip.open(sys.argv[1], "rt", encoding="utf-8") as f:
    raw = json.load(f)

hits = raw.get("hits", {}).get("hits", [])
with open(sys.argv[2], "w", encoding="utf-8") as out:
    for h in hits:
        meta = {"index": {"_index": h.get("_index", "zerolog-events"), "_id": h.get("_id")}}
        out.write(json.dumps(meta, ensure_ascii=False) + "\n")
        out.write(json.dumps(h.get("_source", {}), ensure_ascii=False) + "\n")
PY

if [ -s "${ES_BULK_FILE}" ]; then
  if [ -n "${ES_URL:-}" ]; then
    curl -fsS -X POST "${ES_URL}/_bulk?refresh=true" -H "Content-Type: application/x-ndjson" --data-binary @"${ES_BULK_FILE}" >/dev/null \
      || abort_restore "Elasticsearch _bulk 복원 실패"
  else
    kubectl exec -i -n "${NAMESPACE}" "${ES_POD}" -- curl -fsS -X POST "http://localhost:9200/_bulk?refresh=true" \
      -H "Content-Type: application/x-ndjson" --data-binary @- < "${ES_BULK_FILE}" >/dev/null \
      || abort_restore "kubectl exec Elasticsearch _bulk 복원 실패"
  fi
fi

echo "=== [4/5] 복원 건수 대조 게이트 (ES=${EXPECTED_ES}, PG=${EXPECTED_PG}) ==="
if [ -n "${ES_URL:-}" ]; then
  ES_ACTUAL_JSON="$(curl -fsS "${ES_URL}/_cat/count?format=json")" || abort_restore "복원 후 ES _cat/count 조회 실패"
else
  ES_ACTUAL_JSON="$(kubectl exec -n "${NAMESPACE}" "${ES_POD}" -- curl -fsS "http://localhost:9200/_cat/count?format=json")" \
    || abort_restore "복원 후 ES _cat/count 조회 실패"
fi

ACTUAL_ES="$(python3 -c 'import json,sys; d=json.loads(sys.argv[1]); print(int(d[0]["count"]) if d else 0)' "${ES_ACTUAL_JSON}")"

if [ -n "${PGHOST:-}" ]; then
  ACTUAL_PG="$(psql -h "${PGHOST}" -p "${PGPORT:-5432}" -U "${PG_USER}" -d "${PG_DB}" -At -c "SELECT count(*) FROM alert.alerts;")" \
    || abort_restore "복원 후 PostgreSQL alerts 건수 조회 실패"
else
  ACTUAL_PG="$(kubectl exec -n "${NAMESPACE}" "${PG_POD}" -- psql -U "${PG_USER}" -d "${PG_DB}" -At -c "SELECT count(*) FROM alert.alerts;")" \
    || abort_restore "복원 후 PostgreSQL alerts 건수 조회 실패"
fi
ACTUAL_PG="$(echo "${ACTUAL_PG}" | tr -d '[:space:]')"

if [ "${ACTUAL_ES}" != "${EXPECTED_ES}" ] || [ "${ACTUAL_PG}" != "${EXPECTED_PG}" ]; then
  abort_restore "건수 불일치로 서비스 개방 차단 — ES(실제=${ACTUAL_ES}, 백업=${EXPECTED_ES}), PG(실제=${ACTUAL_PG}, 백업=${EXPECTED_PG})"
fi

echo "=== [5/5] 건수 일치 확인 완료 — 파이프라인 잡 스케일업 및 Gateway Ingress 개방 ==="
for dep in "${PIPELINE_DEPLOYMENTS[@]}"; do
  kubectl scale deployment "${dep}" -n "${NAMESPACE}" --replicas="${TARGET_REPLICAS}" >/dev/null \
    || abort_restore "Deployment(${dep}) 스케일업 실패"
done

kubectl apply -f "${INGRESS_MANIFEST}" >/dev/null \
  || abort_restore "Gateway Ingress 개방 실패"

echo "[OK] 복원 건수 대조 통과(ES=${ACTUAL_ES}, PG=${ACTUAL_PG}) · 파이프라인 기동 및 관제 화면 개방 완료"
