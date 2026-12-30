#!/usr/bin/env bash
# 복원 예행 — S3의 실제 백업을 PC의 PostgreSQL 17 · Elasticsearch 7.10에 넣어 본다. AWS에서는 백업을 읽기만 한다.
#
#   scripts/restore/04_restore_from_zero.sh와 verify_open_alerts_continuity.sh를 고치지 않고 그대로 돌린다.
#   kubectl만 가짜라서 EKS에 닿지 않는다. 탐지 작업 · 알림 저장 · 화면은 없어 그 단계는 이름만 적고 넘어간다.
#   g10r-로 시작하는 컨테이너를 만들고 끝나면 데이터까지 지운다.
#
#   INFRA_03=<infra_03>   필수. DB 초기화 파일과 색인 틀을 여기서 읽는다
#   MANIFEST_KEY=…        볼 백업. 기본은 마지막 백업(snapshots/latest.json)
set -euo pipefail
export MSYS_NO_PATHCONV=1
umask 077

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
RT="${RUNTIME:-docker}"
INFRA_03="$(cd "${INFRA_03:?INFRA_03=<infra_03 폴더>를 준다}" && pwd)"
INIT="${INFRA_03}/k8s/data/postgres-init"
TEMPLATE="${INFRA_03}/k8s/nifi/es/events-template.json"
export ES_LOCAL_PORT="${ES_LOCAL_PORT:-19200}"
[ -d "${INIT}" ] && [ -f "${TEMPLATE}" ] || { echo "[중단] ${INFRA_03}에 postgres-init이나 색인 틀이 없다"; exit 2; }
"${RT}" info >/dev/null 2>&1 || { echo "[중단] ${RT}가 응답하지 않는다"; exit 2; }

W="$(mktemp -d)"
clean() { "${RT}" rm -fv g10r-pg g10r-es >/dev/null 2>&1 || true; }
trap 'clean; rm -rf "${W:?}"' EXIT
clean

echo "== 빈 환경 만들기 (아침의 up.sh 자리)"
pw() { printf '%s' "$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"; }
for v in POSTGRES AUTH_DB DETECT_DB NIFI_DB ALERT_DB REPORT_DB ML_EXPORT_DB; do echo "${v}_PASSWORD=$(pw)"; done > "${W}/pg.env"
"${RT}" create --name g10r-pg --env-file "${W}/pg.env" -e POSTGRES_USER=zerolog -e POSTGRES_DB=zerolog postgres:17-alpine >/dev/null
# 폴더를 연결하지 않고 넣는다. 한글 경로나 권한에 걸리지 않는다
mkdir "${W}/init"
for f in "${INIT}"/*.sql "${INIT}"/*.sh; do tr -d '\r' < "${f}" > "${W}/init/$(basename "${f}")"; done
chmod 755 "${W}/init" "${W}/init"/*
"${RT}" cp "${W}/init/." g10r-pg:/docker-entrypoint-initdb.d/ >/dev/null
"${RT}" start g10r-pg >/dev/null
"${RT}" run -d --name g10r-es -p "127.0.0.1:${ES_LOCAL_PORT}:9200" -e discovery.type=single-node -e ES_JAVA_OPTS="-Xms1g -Xmx1g" \
  -e cluster.routing.allocation.disk.threshold_enabled=false docker.elastic.co/elasticsearch/elasticsearch-oss:7.10.0 >/dev/null
# 초기화 중에는 소켓으로만 받는다. 127.0.0.1로 닿으면 초기화가 끝난 것이다
for i in $(seq 1 61); do
  "${RT}" exec g10r-pg pg_isready -q -h 127.0.0.1 -U zerolog -d zerolog && break
  [ "${i}" -le 60 ] || { echo "[중단] PostgreSQL이 뜨지 않는다"; "${RT}" logs --tail 15 g10r-pg; exit 2; }
  sleep 2
done
for i in $(seq 1 61); do
  curl -sf -m 5 -o /dev/null "http://127.0.0.1:${ES_LOCAL_PORT}/_cluster/health" && break
  [ "${i}" -le 60 ] || { echo "[중단] Elasticsearch가 뜨지 않는다"; "${RT}" logs --tail 15 g10r-es; exit 2; }
  sleep 2
done
curl -sf -m 10 -o /dev/null -X PUT "http://127.0.0.1:${ES_LOCAL_PORT}/_index_template/events" \
  -H 'Content-Type: application/json' --data-binary "@${TEMPLATE}" || { echo "[중단] 색인 틀을 넣지 못했다"; exit 2; }

mkdir "${W}/bin"
cat > "${W}/bin/kubectl" <<'K'
#!/usr/bin/env bash
# postgres-0에서 돌리는 명령만 PC의 컨테이너로 보낸다. 모르는 명령은 실패시킨다.
case "$1 ${2:-}" in
  "config current-context") echo zerolog-eks-rehearsal ;;
  "port-forward "*) exec sleep 86400 ;; # Elasticsearch는 이미 그 포트에 떠 있다
  "scale "* | "wait "* | "rollout "*) echo "$*" >> "${REHEARSAL_LOG}" ;;
  "delete ingress") echo "$*" >> "${REHEARSAL_LOG}" ;;
  "get deployment") ;; # 인증 서비스가 없다
  "exec "*)
    case " $* " in *" postgres-0 "*) ;; *) echo "예행에 없는 파드: $*" >&2; exit 1 ;; esac
    while [ "$1" != "--" ]; do shift; done
    shift
    exec "${REHEARSAL_RT}" exec -i g10r-pg "$@" ;;
  *) echo "예행에 없는 kubectl 명령: $*" >&2; exit 1 ;;
esac
K
chmod 700 "${W}/bin/kubectl"
export PATH="${W}/bin:${PATH}" REHEARSAL_LOG="${W}/calls" REHEARSAL_RT="${RT}"
: > "${REHEARSAL_LOG}"

echo "== 복원 (${MANIFEST_KEY:-snapshots/latest.json})"
SECONDS=0
DETECT_REPLICAS=0 ALERT_WRITER_REPLICAS=0 bash "${ROOT}/scripts/restore/04_restore_from_zero.sh"
TOOK="${SECONDS}"

echo "== 어제의 알림이 이어지는지"
bash "${ROOT}/scripts/verify/verify_open_alerts_continuity.sh" check

echo "== 다시 돌리면 멈추는지 (이미 데이터가 있다)"
if DETECT_REPLICAS=0 ALERT_WRITER_REPLICAS=0 bash "${ROOT}/scripts/restore/04_restore_from_zero.sh" > "${W}/again" 2>&1; then
  echo "FAIL 이미 데이터가 있는데 복원했다"; exit 1
fi
grep -q '알림이 이미' "${W}/again" || { echo "FAIL 다른 이유로 멈췄다"; tail -3 "${W}/again"; exit 1; }
echo "PASS 덮지 않고 멈췄다"
echo "[OK] 복원 예행 통과 (받기 · 넣기 · 대조 ${TOOK}초)"
