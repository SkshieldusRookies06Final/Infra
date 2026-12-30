#!/usr/bin/env bash
# 어제의 알림이 상태 그대로 이어지고, 같은 규칙 · 같은 대상의 이벤트가 오면 새 알림이 되는지 본다(G10-T-003).
#
#   verify_open_alerts_continuity.sh prepare  저녁, 백업 전: 시험 알림 4건(NEW 1 · ACK 1 · CLOSED 2)을 DB에 넣는다
#   verify_open_alerts_continuity.sh check    아침, 복원 뒤: 4건이 그대로인지 본다
#   verify_open_alerts_continuity.sh event    탐지 · 알림 저장이 뜬 뒤: 이벤트 1건을 넣고 새 알림 1건을 기다린다
#
# 전체 건수로 보지 않고 시험 알림을 식별자로 찾는다. 다른 알림이 섞여 있어도 된다.
# 대상 주소는 실제 로그에 나올 수 없는 문서용 주소(RFC 5737)다. 그래서 수집 에이전트가 옛 로그를 다시 읽어도 섞이지 않는다.
# 시험 알림은 DB에 남는다(알림은 지우지 않는다). prepare는 여러 번 돌려도 4건이다.
#
#   VIA=detection  탐지 작업이 없을 때. 이벤트 대신 탐지 결과를 alerts.new에 넣어 알림 저장만 본다
#   WAIT=120       새 알림을 기다리는 초
set -euo pipefail
export MSYS_NO_PATHCONV=1

DATA_NS="${DATA_NS:-zerolog-data}"
PG_POD="${PG_POD:-postgres-0}"
PG_CONTAINER="${PG_CONTAINER:-postgres}"
PG_USER="${PG_USER:-zerolog}"
PG_DB="${PG_DB:-zerolog}"
KAFKA_POD="${KAFKA_POD:-kafka-0}"
KAFKA_CONTAINER="${KAFKA_CONTAINER:-kafka}"
KAFKA_BOOTSTRAP="${KAFKA_BOOTSTRAP:-kafka:9092}"
VIA="${VIA:-event}"
WAIT="${WAIT:-120}"
SETTLE="${SETTLE:-10}"
PY="$(command -v python3 || command -v python)"
RULE="R-006" # SQL Injection · aws_waf · src_ip (G-17a)
TARGET="192.0.2.10"

fail() { echo "[ERROR][CONTINUITY] $*" >&2; exit 1; }
db() { kubectl exec -i -n "${DATA_NS}" "${PG_POD}" -c "${PG_CONTAINER}" -- psql -v ON_ERROR_STOP=1 -q -At -F ' ' -U "${PG_USER}" -d "${PG_DB}"; }

# 시험 알림 4건. detection_id는 이 이름의 SHA-256이라 늘 같다.
SEEDS="(VALUES
  ('G10-T-003/1', '192.0.2.10', 'NEW',    NULL,       NULL),
  ('G10-T-003/2', '192.0.2.11', 'ACK',    'g10-test', NULL),
  ('G10-T-003/3', '192.0.2.12', 'CLOSED', 'g10-test', 'TRUE_POSITIVE'),
  ('G10-T-003/4', '192.0.2.13', 'CLOSED', 'g10-test', 'BENIGN')
) AS s(name, ip, status, assignee, verdict)"

prepare() {
  db <<SQL || fail "시험 알림을 넣지 못했다"
BEGIN;
WITH ins AS (
  INSERT INTO alert.alerts (detection_id, rule_id, engine, source_type, priority, group_key, matched_rules,
                            occurred_at, detected_at, status, assignee_id, verdict)
  SELECT encode(sha256(name::bytea), 'hex'), '${RULE}', 'simple', 'aws_waf', 'P2', jsonb_build_object('src_ip', ip),
         jsonb_build_array(jsonb_build_object('rule_id', '${RULE}', 'priority', 'P2', 'group', jsonb_build_object('src_ip', ip))),
         now(), now(), status, assignee, verdict
  FROM ${SEEDS}
  ON CONFLICT ON CONSTRAINT uq_alerts_detection_id DO NOTHING
  RETURNING id, status
)
INSERT INTO alert.alert_history (alert_id, from_status, to_status, memo, changed_by)
SELECT ins.id, h.f, h.t, 'G10-T-003 시험 준비', h.who
FROM ins JOIN (VALUES (1, NULL, 'NEW', 'SYSTEM'), (2, 'NEW', 'ACK', 'g10-test'), (3, 'ACK', 'CLOSED', 'g10-test')) AS h(n, f, t, who)
  ON h.n <= CASE ins.status WHEN 'NEW' THEN 1 WHEN 'ACK' THEN 2 ELSE 3 END
ORDER BY ins.id, h.n;
COMMIT;
SQL
  echo "[OK] 시험 알림 4건을 넣었다"
}

check() {
  local got
  # 상태 · 담당 · 판정과 이력의 마지막 상태까지 본다. 이력 줄 수는 NEW 1 · ACK 2 · CLOSED 3이다.
  got="$(db <<SQL
SELECT s.name, s.status, coalesce(a.status, '없음'),
       coalesce(a.assignee_id IS NOT DISTINCT FROM s.assignee AND a.verdict IS NOT DISTINCT FROM s.verdict
                AND a.group_key->>'src_ip' = s.ip, false)
       AND h.n = CASE s.status WHEN 'NEW' THEN 1 WHEN 'ACK' THEN 2 ELSE 3 END
       AND h.last IS NOT DISTINCT FROM s.status
FROM ${SEEDS}
LEFT JOIN alert.alerts a ON a.detection_id = encode(sha256(s.name::bytea), 'hex')
LEFT JOIN LATERAL (
  SELECT count(*) AS n, (array_agg(to_status ORDER BY id DESC))[1] AS last FROM alert.alert_history WHERE alert_id = a.id
) h ON true
ORDER BY s.name;
SQL
)" || fail "알림을 읽지 못했다"
  local bad=0 name want now same
  while read -r name want now same; do
    if [ "${want}" = "${now}" ] && [ "${same}" = "t" ]; then
      echo "  같음 ${name}: ${now}"
    else
      echo "  [다름] ${name}: 기대 ${want} · 지금 ${now} · 담당 · 판정 · 이력 $([ "${same}" = "t" ] && echo 같음 || echo 다름)"
      bad=1
    fi
  done <<< "${got}"
  [ "${bad}" = "0" ] || fail "어제의 알림이 그대로가 아니다"
  echo "[OK] 미종결 2건(NEW · ACK)과 종결 2건이 그대로다"
}

# 같은 규칙 · 같은 대상의 알림 가운데 시험 준비로 넣은 것을 뺀 수. 상태마다 센다.
today() {
  db <<SQL
SELECT count(*) FILTER (WHERE status = 'NEW'), count(*) FROM alert.alerts
WHERE rule_id = '${RULE}' AND group_key->>'src_ip' = '${TARGET}'
  AND detection_id <> encode(sha256('G10-T-003/1'::bytea), 'hex');
SQL
}

message() {
  "${PY}" - "${VIA}" "${RULE}" "${TARGET}" <<'PY'
import datetime
import hashlib
import json
import sys

via, rule, ip = sys.argv[1:4]
now = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")
raw = json.dumps({"test": "G10-T-003", "at": now})
event_id = hashlib.sha256(("aws_waf\n" + raw).encode()).hexdigest()
web = {"http_method": "GET", "url_path": "/rest/products/search", "url_query": "q=1 UNION SELECT 1"}
if via == "event":
    m = {"event_id": event_id, "@timestamp": now, "event_count": 1, "ingested_at": now, "source_type": "aws_waf",
         "host": "g10-test", "action": "allow", **web, "src_ip": ip, "message": "G10-T-003 test event", "raw": raw}
    key = ip
else:
    group = {"src_ip": ip}
    m = {"detection_id": hashlib.sha256(f"{event_id}|{rule}".encode()).hexdigest(), "rule_id": rule, "engine": "simple",
         "source_type": "aws_waf", "priority": "P2", "group": group,
         "matched_rules": [{"rule_id": rule, "priority": "P2", "group": group}], "occurred_at": now, "detected_at": now, **web}
    key = rule + ip
print(key + "\t" + json.dumps(m, ensure_ascii=False))
PY
}

event() {
  local topic new0 all0 new1 all1 waited=0
  case "${VIA}" in event) topic=logs.normalized ;; detection) topic=alerts.new ;; *) fail "VIA는 event나 detection이다: ${VIA}" ;; esac
  check
  read -r new0 all0 <<< "$(today)" || fail "알림을 읽지 못했다"
  [ -n "${all0}" ] || fail "알림을 읽지 못했다"
  message > "${WORK}/message"
  kubectl exec -i -n "${DATA_NS}" "${KAFKA_POD}" -c "${KAFKA_CONTAINER}" -- /opt/kafka/bin/kafka-console-producer.sh \
    --bootstrap-server "${KAFKA_BOOTSTRAP}" --topic "${topic}" --property parse.key=true < "${WORK}/message" || fail "${topic}에 넣지 못했다"
  echo "  ${topic}에 1건을 넣었다. 새 알림을 기다린다(최대 ${WAIT}초)"
  while :; do
    read -r new1 all1 <<< "$(today)"
    [ -n "${all1}" ] || fail "알림을 읽지 못했다"
    [ "${all1}" = "${all0}" ] || break
    [ "${waited}" -lt "${WAIT}" ] || fail "${WAIT}초 안에 새 알림이 생기지 않았다. detect-job · alert-writer가 떠 있는지, 규칙 ${RULE}이 있는지 본다"
    sleep 2
    waited=$((waited + 2))
  done
  sleep "${SETTLE}" # 둘이 생기지 않는지 조금 더 본다
  read -r new1 all1 <<< "$(today)"
  [ "$((all1 - all0))" = "1" ] && [ "$((new1 - new0))" = "1" ] || fail "새 알림이 NEW 1건이 아니다: 늘어난 알림 $((all1 - all0))건 · NEW $((new1 - new0))건"
  echo "  새 알림 1건(NEW)"
  check
}

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK:?}"' EXIT
case "${1:-}" in
  prepare | check | event) "$1" ;;
  *) fail "쓰는 법: $(basename "$0") prepare | check | event" ;;
esac
