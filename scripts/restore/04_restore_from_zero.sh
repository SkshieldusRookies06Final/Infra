#!/usr/bin/env bash
# 아침 복원 — S3의 마지막 백업을 넣고 건수가 같을 때만 탐지 작업과 알림 저장을 시작한다.
#
#   infra_03/k8s/scripts/up.sh(탐지 · 알림 저장 0개)가 끝난 뒤, 수집 에이전트를 켜기 전에 돌린다.
#   건수가 다르면 관제 화면 Ingress를 내리고 두 작업을 0개로 둔 채 1로 끝난다.
#
#   DETECT_REPLICAS · ALERT_WRITER_REPLICAS  건수가 맞은 뒤 띄울 개수(기본 1)
#   MANIFEST_KEY=snapshots/<시각>/backup_manifest.json  다른 날의 백업을 쓴다
#   RESUME=1     복원하다 멈춘 환경에서 다시 돌린다(이미 들어간 데이터를 백업으로 덮는다)
#   FIRST_RUN=1  백업이 없는 첫날. 넣는 것 없이 두 작업만 시작한다
set -euo pipefail
export MSYS_NO_PATHCONV=1
umask 077

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REGION="${AWS_REGION:-ap-northeast-2}"
BACKUP_BUCKET="${BACKUP_BUCKET:-zerolog-backup-ap-northeast-2}"
MANIFEST_KEY="${MANIFEST_KEY:-snapshots/latest.json}"
CLUSTER_NAME="${CLUSTER_NAME:-zerolog-eks}"
NS="${DATA_NS:-zerolog-data}"
APP_NS="${APP_NS:-zerolog-app}"
PG_USER="${PG_USER:-zerolog}"
PG_DB="${PG_DB:-zerolog}"
ES_LOCAL_PORT="${ES_LOCAL_PORT:-19200}"
DETECT_REPLICAS="${DETECT_REPLICAS:-1}"
ALERT_WRITER_REPLICAS="${ALERT_WRITER_REPLICAS:-1}"
PY="$(command -v python3 || command -v python)"

fail() { echo "[ERROR][RESTORE_ABORT] $*" >&2; exit 1; }

WORK="$(mktemp -d)"
PF=""
cleanup() { [ -z "${PF}" ] || kill "${PF}" 2>/dev/null || true; rm -rf "${WORK:?}"; }
trap cleanup EXIT
cd "${WORK}"

psql_pod() { kubectl exec -i -n "${NS}" postgres-0 -c postgres -- psql -v ON_ERROR_STOP=1 -q -At -U "${PG_USER}" -d "${PG_DB}" "$@"; }

echo "=== [1/5] 대상 확인"
CTX="$(kubectl config current-context)" || fail "kubeconfig가 연결돼 있지 않다"
case "${CTX}" in *"${CLUSTER_NAME}"*) ;; *) fail "지금 연결된 클러스터가 ${CLUSTER_NAME}이 아니다: ${CTX}" ;; esac
for t in "${NS} detect-job" "${APP_NS} alert-writer"; do
  # shellcheck disable=SC2086
  set -- ${t}
  kubectl scale "deployment/$2" -n "$1" --replicas=0 >/dev/null || fail "$2 를 0개로 두지 못했다"
  kubectl wait --for=delete pod -l "app=$2" -n "$1" --timeout=120s >/dev/null || fail "$2 파드가 남아 있다"
done

kubectl port-forward -n "${NS}" pod/elasticsearch-0 "${ES_LOCAL_PORT}:9200" > forward.log 2>&1 &
PF=$!
ES="http://127.0.0.1:${ES_LOCAL_PORT}"

start_jobs() {
  local rules
  rules="$(psql_pod -c 'SELECT count(*) FROM detect.detect_rules' < /dev/null)" || fail "탐지 규칙 수를 읽지 못했다"
  if [ "${rules}" = "0" ] && [ "${DETECT_REPLICAS}" != "0" ]; then
    echo "  [주의] 탐지 규칙이 0개라 detect-job을 띄우지 않는다(규칙이 없으면 시작하자마자 멈춘다)"
    DETECT_REPLICAS=0
  fi
  kubectl scale deployment/alert-writer -n "${APP_NS}" --replicas="${ALERT_WRITER_REPLICAS}" >/dev/null || fail "alert-writer를 띄우지 못했다"
  kubectl scale deployment/detect-job -n "${NS}" --replicas="${DETECT_REPLICAS}" >/dev/null || fail "detect-job을 띄우지 못했다"
  echo "  alert-writer ${ALERT_WRITER_REPLICAS}개 · detect-job ${DETECT_REPLICAS}개"
}

if [ "${FIRST_RUN:-0}" = "1" ]; then
  echo "FIRST_RUN=1 — 복원하지 않는다"
  start_jobs
  exit 0
fi

echo "=== [2/5] 백업 받기 (${MANIFEST_KEY})"
aws s3 cp "s3://${BACKUP_BUCKET}/${MANIFEST_KEY}" manifest.json --region "${REGION}" --only-show-errors \
  || fail "백업 기록을 받지 못했다. 백업이 없는 첫날이면 FIRST_RUN=1"
"${PY}" - keys < "${HERE}/restore_check.py" > keys.txt || fail "백업 기록을 읽지 못했다"
{ read -r PG_KEY; read -r ES_KEY; } < keys.txt
aws s3 cp "s3://${BACKUP_BUCKET}/${PG_KEY}" zerolog.dump --region "${REGION}" --only-show-errors || fail "받지 못했다: ${PG_KEY}"
aws s3 cp "s3://${BACKUP_BUCKET}/${ES_KEY}" events.ndjson.gz --region "${REGION}" --only-show-errors || fail "받지 못했다: ${ES_KEY}"
"${PY}" - sha < "${HERE}/restore_check.py" || fail "받은 파일이 백업한 것과 다르다"

echo "=== [3/5] 넣기"
if [ "${RESUME:-0}" != "1" ]; then
  BEFORE="$(psql_pod -c 'SELECT count(*) FROM alert.alerts' < /dev/null)" || fail "알림 수를 읽지 못했다"
  [ "${BEFORE}" = "0" ] || fail "알림이 이미 ${BEFORE}건 있다. 새로 만든 환경이 아니면 복원하지 않는다(다시 돌리는 것이면 RESUME=1)"
  "${PY}" - empty "${ES}" < "${HERE}/es_load.py" || fail "이벤트가 이미 있다. 수집 에이전트를 멈추고 확인한다(다시 돌리는 것이면 RESUME=1)"
fi

# 덤프에 행이 있는 테이블만 비우고 넣는다. 덤프에서 비어 있던 테이블은 오늘 초기화 파일이 넣은 것을 남긴다.
# 한 트랜잭션이라 중간에 실패하면 아무것도 바뀌지 않는다.
"${PY}" - sql < "${HERE}/restore_check.py" > truncate.sql || fail "SQL을 만들지 못했다"
cp "${HERE}/fix_sequences.sql" fix_sequences.sql
{
  echo 'BEGIN;'
  cat truncate.sql
  kubectl exec -i -n "${NS}" postgres-0 -c postgres -- pg_restore --data-only --disable-triggers -f - < zerolog.dump || exit 1
  cat fix_sequences.sql
  echo 'COMMIT;'
} | psql_pod > /dev/null || fail "PostgreSQL 복원 실패(되돌렸다)"
"${PY}" - load "${ES}" events.ndjson.gz < "${HERE}/es_load.py" || fail "Elasticsearch 복원 실패"

echo "=== [4/5] 건수 대조"
"${PY}" - count-sql < "${HERE}/restore_check.py" > count.sql || fail "SQL을 만들지 못했다"
psql_pod -F ' ' < count.sql > pg_actual.txt || fail "복원한 건수를 읽지 못했다"
"${PY}" - count "${ES}" < "${HERE}/es_load.py" > es_actual.json || fail "복원한 문서 수를 읽지 못했다"
if ! "${PY}" - compare < "${HERE}/restore_check.py"; then
  kubectl delete ingress console -n "${APP_NS}" --ignore-not-found >/dev/null \
    || echo "[ERROR] 관제 화면 Ingress를 내리지 못했다. 손으로 지운다: kubectl delete ingress console -n ${APP_NS}" >&2
  fail "건수가 달라 서비스를 열지 않는다. 원인을 고친 뒤 RESUME=1로 다시 돌리고, up.sh를 FROM=11로 돌려 화면을 연다"
fi

echo "=== [5/5] 시작"
# 사원인증키는 인증 서비스가 뜰 때 넣는다. 복원이 어제 값으로 덮었으므로 다시 띄운다.
if [ -n "$(kubectl get deployment auth -n "${APP_NS}" --ignore-not-found -o name)" ]; then
  kubectl rollout restart deployment/auth -n "${APP_NS}" >/dev/null || fail "인증 서비스를 다시 띄우지 못했다"
fi
start_jobs
echo "[OK] 복원 완료. 이제 수집 에이전트를 켠다"
