#!/usr/bin/env bash
# 종료 전 백업 — 관제 PostgreSQL과 Elasticsearch를 S3에 올린다. Redmine은 넣지 않는다(infra_03의 down.sh가 따로 한다).
#
#   infra_03/k8s/scripts/down.sh가 부른다:  BACKUP_SCRIPT=<이 파일> down.sh
#   이 스크립트가 0이 아닌 값으로 끝나면 down.sh는 환경을 지우지 않는다.
#
# 순서: 버킷 확인 → 유입이 멈추고 큐가 비었는지 확인 → PostgreSQL → Elasticsearch → 업로드 · 대조 → latest.json
# latest.json은 맨 끝에 바꾼다. 중간에 실패하면 아침 복원은 어제 백업을 본다.
#
#   SKIP_DRAIN=1        유입 · 지연 확인을 건너뛴다(남은 로그가 사라질 수 있다)
#   ALLOW_NIFI_QUEUE=1  NiFi 큐에 남은 것이 있어도 진행한다(남은 것은 클러스터와 함께 사라진다)
set -euo pipefail
export MSYS_NO_PATHCONV=1 # Git Bash가 /opt/... 같은 파드 안 경로를 바꾸지 않게 한다
umask 077

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REGION="${AWS_REGION:-ap-northeast-2}"
BACKUP_BUCKET="${BACKUP_BUCKET:-zerolog-backup-ap-northeast-2}"
NS="${DATA_NS:-zerolog-data}"
PG_USER="${PG_USER:-zerolog}"
PG_DB="${PG_DB:-zerolog}"
ES_LOCAL_PORT="${ES_LOCAL_PORT:-19200}"
DRAIN_TRIES="${DRAIN_TRIES:-20}"
DRAIN_SLEEP="${DRAIN_SLEEP:-15}"
PY="$(command -v python3 || command -v python)"
TS="$(date -u +%Y%m%dT%H%M%SZ)"
PREFIX="snapshots/${TS}"

fail() { echo "[ERROR][BACKUP_ABORT] $*" >&2; exit 1; }

WORK="$(mktemp -d)"
PF=""
cleanup() { [ -z "${PF}" ] || kill "${PF}" 2>/dev/null || true; rm -rf "${WORK:?}"; }
trap cleanup EXIT
cd "${WORK}" # 아래 파일 이름은 모두 이 폴더 기준이다

echo "=== [1/5] 백업 버킷 확인 (${BACKUP_BUCKET})"
aws s3api head-bucket --bucket "${BACKUP_BUCKET}" --region "${REGION}" >/dev/null \
  || fail "버킷에 닿지 않는다. 404면 terraform/backup-s3를 먼저 적용하고, 403이면 다른 계정의 버킷이다"
aws s3api get-public-access-block --bucket "${BACKUP_BUCKET}" --region "${REGION}" --output json > pab.json \
  || fail "공개 차단 설정을 읽지 못했다"
"${PY}" -c '
import json, sys
c = json.load(open("pab.json"))["PublicAccessBlockConfiguration"]
sys.exit(not all(c.get(k) for k in ("BlockPublicAcls", "IgnorePublicAcls", "BlockPublicPolicy", "RestrictPublicBuckets")))
' || fail "버킷의 공개 차단 네 항목이 모두 켜져 있지 않다"

echo "=== [2/5] 유입이 멈추고 큐가 비었는지"
kafka() { kubectl exec -n "${NS}" kafka-0 -c kafka -- "/opt/kafka/bin/$1" --bootstrap-server kafka:9092 "${@:2}"; }
if [ "${SKIP_DRAIN:-0}" = "1" ]; then
  echo "  SKIP_DRAIN=1 — 확인하지 않는다"
else
  ok=0
  for i in $(seq 1 "${DRAIN_TRIES}"); do
    kafka kafka-get-offsets.sh > offsets.before || fail "Kafka 오프셋을 읽지 못했다"
    kafka kafka-consumer-groups.sh --describe --all-groups > groups.txt || fail "소비자 그룹을 읽지 못했다"
    # LAG이 숫자가 아니면(커밋한 적 없음) 로그 끝 오프셋을 지연으로 센다
    LAG="$(awk '$2 ~ /^(logs|alerts)\./ && $3 ~ /^[0-9]+$/ { s += ($6 ~ /^[0-9]+$/) ? $6 : $5 } END { print s + 0 }' groups.txt)"
    sleep "${DRAIN_SLEEP}"
    kafka kafka-get-offsets.sh > offsets.after || fail "Kafka 오프셋을 읽지 못했다"
    if [ "${LAG}" = "0" ] && cmp -s offsets.before offsets.after; then ok=1; break; fi
    echo "  기다리는 중(${i}/${DRAIN_TRIES}): 지연 ${LAG}건, 새로 들어오는 로그 $(cmp -s offsets.before offsets.after && echo 없음 || echo 있음)"
  done
  [ "${ok}" = "1" ] || fail "로그가 계속 들어오거나 지연이 남아 있다. 관제 대상 EC2의 수집 에이전트와 Fluent Bit을 먼저 멈춘다"
  echo "  유입 없음 · 지연 0"
fi

# 파드 안의 계정으로 묻는다. 값은 화면에 나오지 않는다.
# shellcheck disable=SC2016
QUEUED="$(kubectl exec -n "${NS}" nifi-0 -c nifi -- sh -c '
  U="https://$(hostname):8443/nifi-api"
  T="$(curl -sfk --data-urlencode "username=$SINGLE_USER_CREDENTIALS_USERNAME" --data-urlencode "password=$SINGLE_USER_CREDENTIALS_PASSWORD" "$U/access/token")" || exit 1
  curl -sfk -H "Authorization: Bearer $T" "$U/flow/status"' | "${PY}" -c 'import json, sys; print(json.load(sys.stdin)["controllerStatus"]["flowFilesQueued"])')" \
  || fail "NiFi 큐를 읽지 못했다"
if [ "${QUEUED}" != "0" ]; then
  [ "${ALLOW_NIFI_QUEUE:-0}" = "1" ] || fail "NiFi 큐에 ${QUEUED}묶음이 남아 있다. 확인한 뒤 버려도 되면 ALLOW_NIFI_QUEUE=1"
  echo "  [주의] NiFi 큐에 남은 ${QUEUED}묶음은 백업에 들어가지 않는다"
else
  echo "  NiFi 큐 0"
fi

echo "=== [3/5] PostgreSQL (ADR-139: 데이터만)"
kubectl exec -n "${NS}" postgres-0 -c postgres -- pg_dump -Fc --data-only -U "${PG_USER}" -d "${PG_DB}" > zerolog.dump \
  || fail "pg_dump 실패"
# 건수는 덤프에서 센다. DB에 따로 물으면 그 사이에 바뀐 값과 어긋난다. 덤프가 읽히는지도 여기서 드러난다.
kubectl exec -i -n "${NS}" postgres-0 -c postgres -- pg_restore --data-only -f - < zerolog.dump > zerolog.sql \
  || fail "만든 덤프를 읽지 못한다"
"${PY}" - < "${HERE}/pg_counts.py" zerolog.sql > pg.json || fail "덤프에서 건수를 세지 못했다"
rm -f zerolog.sql

echo "=== [4/5] Elasticsearch"
kubectl port-forward -n "${NS}" pod/elasticsearch-0 "${ES_LOCAL_PORT}:9200" > forward.log 2>&1 &
PF=$!
"${PY}" - "http://127.0.0.1:${ES_LOCAL_PORT}" events.ndjson.gz < "${HERE}/es_dump.py" > es.json \
  || fail "Elasticsearch 문서를 다 받지 못했다"

echo "=== [5/5] S3에 올리고 대조"
"${PY}" - "${TS}" "${BACKUP_BUCKET}" "${PREFIX}" < "${HERE}/make_manifest.py" > backup_manifest.json || fail "기록 파일을 만들지 못했다"
for f in zerolog.dump events.ndjson.gz backup_manifest.json; do
  aws s3 cp "${f}" "s3://${BACKUP_BUCKET}/${PREFIX}/${f}" --sse AES256 --region "${REGION}" --only-show-errors || fail "업로드 실패: ${f}"
  REMOTE="$(aws s3api head-object --bucket "${BACKUP_BUCKET}" --key "${PREFIX}/${f}" --region "${REGION}" --query ContentLength --output text)" \
    || fail "올린 파일을 확인하지 못했다: ${f}"
  [ "${REMOTE//[[:space:]]/}" = "$(wc -c < "${f}" | tr -d '[:space:]')" ] || fail "올린 크기가 다르다: ${f}"
done
aws s3 cp backup_manifest.json "s3://${BACKUP_BUCKET}/snapshots/latest.json" --sse AES256 --region "${REGION}" --only-show-errors \
  || fail "latest.json을 바꾸지 못했다"

"${PY}" -c '
import json
c = json.load(open("backup_manifest.json", encoding="utf-8"))["counts"]
print("  이벤트 %d건 · 알림 %d건 %s" % (c["es_doc_count"], c["pg_alert_count"], c["pg_alerts_by_status"]))'
echo "[OK] 백업 완료: s3://${BACKUP_BUCKET}/${PREFIX}/"
