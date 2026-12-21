#!/usr/bin/env bash
set -euo pipefail

if [ -z "${RUNTIME:-}" ]; then
  if command -v docker >/dev/null 2>&1 && [ "$(docker inspect -f '{{.State.Running}}' nifi-postgres 2>/dev/null)" = "true" ]; then
    RUNTIME=docker
  elif command -v nerdctl >/dev/null 2>&1 && [ "$(nerdctl inspect -f '{{.State.Running}}' nifi-postgres 2>/dev/null)" = "true" ]; then
    RUNTIME=nerdctl
  elif command -v docker >/dev/null 2>&1; then
    RUNTIME=docker
  else
    RUNTIME=nerdctl
  fi
fi

DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd "$DIR/../.." && pwd)

set -a
source "$DIR/.env"
source "$DIR/.env.secrets"
set +a

echo "=== 0. Target Stack Versions (.env SSOT) ==="
cat << VER
- Data Tier : ${ES_IMAGE} | ${KIBANA_IMAGE} | ${KAFKA_IMAGE} | ${POSTGRES_IMAGE} | ${REDIS_IMAGE}
- App Tier  : ${NIFI_IMAGE} | ${SPARK_IMAGE} | ${CONTROL_PLANE_IMAGE}
- DMZ Tier  : ${WAF_IMAGE} | ${FRONTEND_IMAGE} | ${GRAFANA_IMAGE} | ${FLUENTBIT_IMAGE}
VER

echo -e "\n=== 1. Endpoint Health Checks ==="
echo "WAF healthz: $(curl -s http://127.0.0.1:18080/healthz || echo 'DOWN')"
echo "Control-Plane (${CONTROL_PLANE_PORT}) health: $(curl -s http://127.0.0.1:${CONTROL_PLANE_PORT}/actuator/health || echo 'DOWN')"
echo "NiFi UI (${NIFI_WEB_PORT}) HTTPS: $(curl -k -s -o /dev/null -w '%{http_code}' https://127.0.0.1:${NIFI_WEB_PORT}/nifi/)"
echo "NiFi ListenHTTP (${NIFI_LISTEN_PORT}) status: $(curl -s -o /dev/null -w '%{http_code}' -X POST http://127.0.0.1:${NIFI_LISTEN_PORT}/contentListener -d '{}' || true)"
echo "Elasticsearch (${ES_IMAGE##*:}) status: $(curl -s http://127.0.0.1:9200/_cluster/health | grep -o '"status":"[^"]*"' || echo 'DOWN')"
echo "Kibana (${KIBANA_IMAGE##*:}) api/status HTTP: $(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:5601/api/status)"
echo "Spark Master UI (8081) HTTP: $(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8081/)"
echo "Spark Worker UI (8082) HTTP: $(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8082/)"
echo "Grafana (3000) HTTP: $(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:3000/api/health)"

echo -e "\n=== 2. Runtime Version Verification (${POSTGRES_IMAGE} / ${SPARK_IMAGE} / ${REDIS_IMAGE}) ==="
"$RUNTIME" exec nifi-postgres postgres --version
"$RUNTIME" exec nifi-spark-master spark-submit --version 2>&1 | grep -E "version|Scala" | head -n 3
"$RUNTIME" exec nifi-redis redis-server --version
echo "PostgreSQL G-01 + Control Plane Tables:"
"$RUNTIME" exec nifi-postgres psql -U "${POSTGRES_USER}" -d "${POSTGRES_DB}" -c "\dt" | grep -E "detect_rules|assets|geoip|blocked_ips|detection_rules|alerts|audit_logs"

echo -e "\n=== 3. Kafka KRaft Topics (${KAFKA_IMAGE}) - 8 Topics Check ==="
TOPICS_LIST=$("$RUNTIME" exec nifi-kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list)
echo "$TOPICS_LIST"
for req_t in "${KAFKA_RAW_TRAIL_TOPIC}" "${KAFKA_RAW_WAF_TOPIC}" "${KAFKA_RAW_JUICE_TOPIC}" "${KAFKA_NORMALIZED_TOPIC}" "${KAFKA_ALERTS_TOPIC}" "${KAFKA_DLQ_PRE_TOPIC}" "${KAFKA_DLQ_POST_TOPIC}" "${KAFKA_RULES_CHANGED_TOPIC:-rules.changed}"; do
  if ! echo "$TOPICS_LIST" | grep -qx "$req_t"; then
    echo "[FAIL] Missing required G-01 Kafka topic: $req_t"
    exit 1
  fi
done
echo "[OK] All 8 G-01 Kafka topics present."

echo -e "\n=== 4. NiFi Flow & Kafka3ConnectionService Check (${NIFI_IMAGE}) ==="
python3 - << 'PYEOF'
import json, os, ssl, urllib.parse, urllib.request

ctx = ssl._create_unverified_context()
port = os.environ.get("NIFI_WEB_PORT", "8090")
base = f"https://127.0.0.1:{port}/nifi-api"
token = urllib.request.urlopen(
    urllib.request.Request(
        f"{base}/access/token",
        data=urllib.parse.urlencode({
            "username": os.environ["NIFI_SINGLE_USER_USERNAME"],
            "password": os.environ["NIFI_SINGLE_USER_PASSWORD"],
        }).encode(),
        headers={"Content-Type": "application/x-www-form-urlencoded"},
    ),
    context=ctx,
).read().decode()
headers = {"Authorization": f"Bearer {token}"}
def get(path: str) -> dict:
    return json.loads(urllib.request.urlopen(urllib.request.Request(f"{base}{path}", headers=headers), context=ctx).read())

pgs = get("/flow/process-groups/root")["processGroupFlow"]["flow"].get("processGroups", [])
if not pgs:
    print("[WARN] No NiFi Process Group deployed.")
    raise SystemExit(0)

pg_id = pgs[0]["id"]
flow = get(f"/flow/process-groups/{pg_id}")["processGroupFlow"]["flow"]
pubs = [p for p in flow["processors"] if "PublishKafka" in p["component"]["type"]]
cons = [p for p in flow["processors"] if "ConsumeKafka" in p["component"]["type"]]
all_errs = [(p["component"]["name"], p["component"].get("validationErrors", [])) for p in flow["processors"] if p["component"].get("validationErrors")]
cs_id = pubs[0]["component"]["config"]["properties"]["Kafka Connection Service"]
cs = get(f"/controller-services/{cs_id}")["component"]

print(f"Kafka3ConnectionService: state={cs['state']} | bootstrap={cs['properties'].get('bootstrap.servers')} | protocol={cs['properties'].get('security.protocol')}")
for c in cons:
    print(f"ConsumeKafka           : state={c['component']['state']} | topics={c['component']['config']['properties'].get('Topics')}")
for pub in pubs:
    print(f"PublishKafka           : state={pub['component']['state']} | topic={pub['component']['config']['properties'].get('Topic Name')} | acks={pub['component']['config']['properties'].get('acks')}")
print(f"Validation Errors      : {len(all_errs)} ({all_errs})")
if all_errs:
    raise SystemExit(1)
PYEOF

echo -e "\n=== 5. Fluent-Bit -> Control-Plane E2E Ingest (Normal + DLQ) ==="
curl -s -o /dev/null -w "Fluent-Bit Normal ECS HTTP: %{http_code}\n" -X POST http://127.0.0.1:8888/ \
  -H "Content-Type: application/json" \
  -d '{"@timestamp":"2026-12-05T07:30:00Z","tenant_id":"juice-shop","event":{"id":"nifi-e2e-ok-001","outcome":"failure"},"log_type":"waf","status":403,"message":"WAF SQLi blocked test"}'
curl -s -o /dev/null -w "Fluent-Bit Missing-Field DLQ HTTP: %{http_code}\n" -X POST http://127.0.0.1:8888/ \
  -H "Content-Type: application/json" \
  -d '{"tenant_id":"juice-shop","message":"nifi-dlq-test"}'
sleep 2
curl -s "http://127.0.0.1:9200/_cat/indices/logs-*?v"

echo -e "\n=== 6. AWS (WAF/CloudTrail) -> Kafka Raw -> NiFi ConsumeKafka -> ${KAFKA_NORMALIZED_TOPIC} -> Zoose -> ${KAFKA_ALERTS_TOPIC} ==="
"$RUNTIME" run --rm --network zerolog-nifi-net \
  -v "${REPO_ROOT}/Z-Login/Zoose/spark-ml/jobs:/jobs:ro" \
  python:3.11-slim \
  bash -c "pip install -q kafka-python >/dev/null 2>&1 && AWS_OFFLINE="${AWS_OFFLINE:-1}" AWS_ACCESS_KEY_ID="" AWS_SECRET_ACCESS_KEY="" python3 /jobs/aws_log_shipper.py --target kafka --bootstrap nifi-kafka:9092"

echo "Sending malformed JSON to ${KAFKA_RAW_TRAIL_TOPIC} to verify Pre-Normalize DLQ (${KAFKA_DLQ_PRE_TOPIC})..."
echo "{broken-json-e2e-test" | "$RUNTIME" exec -i nifi-kafka /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic "${KAFKA_RAW_TRAIL_TOPIC}"

sleep 4
"$RUNTIME" exec nifi-kafka /opt/kafka/bin/kafka-console-consumer.sh \
  --bootstrap-server localhost:9092 \
  --topic "${KAFKA_NORMALIZED_TOPIC}" \
  --from-beginning --max-messages 2 --timeout-ms 10000 2>/dev/null | \
  REPO_ROOT="$REPO_ROOT" python3 -c '
import json, os, sys
sys.path.insert(0, os.path.join(os.environ["REPO_ROOT"], "Z-Login/Zoose/spark-ml/jobs"))
from cef_rule_and_xgboost import parse_normalized_record

count = 0
for line in sys.stdin:
    line = line.strip()
    if not line.startswith("{"):
        continue
    count += 1
    res = parse_normalized_record(line)
    print(json.dumps({
        "parsed": res["parsed"],
        "logType": res.get("extensions", {}).get("logType"),
        "matched_rule": res.get("matched_rule"),
        "current_stage": res.get("pipeline", {}).get("current_stage"),
    }, ensure_ascii=False))
print(f"Total consumed & verified: {count}")
'
echo "Pre-Normalize DLQ (${KAFKA_DLQ_PRE_TOPIC}) sample:"
"$RUNTIME" exec nifi-kafka /opt/kafka/bin/kafka-console-consumer.sh \
  --bootstrap-server localhost:9092 \
  --topic "${KAFKA_DLQ_PRE_TOPIC}" \
  --from-beginning --max-messages 1 --timeout-ms 5000 2>/dev/null || true

echo "Zoose Kafka Stream (--consume -> ${KAFKA_ALERTS_TOPIC}):"
"$RUNTIME" run --rm --network zerolog-nifi-net \
  -v "${REPO_ROOT}/Z-Login/Zoose/spark-ml:/opt/zerolog:ro" \
  -e CORE_KAFKA_BOOTSTRAP=nifi-kafka:9092 \
  -e NORMALIZED_INPUT_TOPIC="${KAFKA_NORMALIZED_TOPIC}" \
  -e ALERT_OUTPUT_TOPIC="${KAFKA_ALERTS_TOPIC}" \
  -e DLQ_OUTPUT_TOPIC="${KAFKA_DLQ_POST_TOPIC}" \
  python:3.11-slim \
  bash -c "pip install -q kafka-python >/dev/null 2>&1 && python3 /opt/zerolog/jobs/cef_rule_and_xgboost.py --consume --max-messages 2 --timeout-ms 8000"

echo -e "\n=== 7. Container & Memory Usage (<= 25.5GB) ==="
"$RUNTIME" stats --no-stream

echo -e "\n=== 8. Kernel OOM Check ==="
dmesg -T 2>/dev/null | grep -i oom-killer | tail -n 5 || echo "No OOM events"
