#!/usr/bin/env bash
set -euo pipefail

DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ENV_FILE="$DIR/.env"
SECRETS_FILE="$DIR/.env.secrets"

if [[ ! -f "$ENV_FILE" || ! -f "$SECRETS_FILE" ]]; then
  echo "[ERROR] .env 또는 .env.secrets 파일이 없습니다: $DIR"
  exit 1
fi

set -a
source "$ENV_FILE"
source "$SECRETS_FILE"
set +a

MERGED_ENV=$(mktemp /tmp/zerolog-nifi-env.XXXXXX)
trap 'rm -f "$MERGED_ENV"' EXIT
cat "$ENV_FILE" "$SECRETS_FILE" > "$MERGED_ENV"

compose_cmd() {
  nerdctl compose --env-file "$MERGED_ENV" "$@"
}

ensure_images() {
  if ! nerdctl image inspect "${KAFKA_IMAGE}" >/dev/null 2>&1; then
    if ! nerdctl pull "${KAFKA_IMAGE}" >/dev/null 2>&1; then
      echo "[INFO] ${KAFKA_IMAGE} 태그 미존재 -> apache/kafka:4.0.0(또는 latest)로 폴백 태깅"
      if nerdctl pull apache/kafka:4.0.0 >/dev/null 2>&1; then
        nerdctl tag apache/kafka:4.0.0 "${KAFKA_IMAGE}"
      else
        nerdctl pull apache/kafka:latest
        nerdctl tag apache/kafka:latest "${KAFKA_IMAGE}"
      fi
    fi
  fi

  if ! nerdctl image inspect "${NIFI_IMAGE}" >/dev/null 2>&1; then
    if ! nerdctl pull "${NIFI_IMAGE}" >/dev/null 2>&1; then
      echo "[INFO] ${NIFI_IMAGE} 태그 미존재 -> apache/nifi:2.2.0(또는 latest)로 폴백 태깅"
      if nerdctl pull apache/nifi:2.2.0 >/dev/null 2>&1; then
        nerdctl tag apache/nifi:2.2.0 "${NIFI_IMAGE}"
      else
        nerdctl pull apache/nifi:latest
        nerdctl tag apache/nifi:latest "${NIFI_IMAGE}"
      fi
    fi
  fi

  if ! nerdctl image inspect "${SPARK_IMAGE}" >/dev/null 2>&1; then
    if ! nerdctl pull "${SPARK_IMAGE}" >/dev/null 2>&1; then
      nerdctl pull bitnamilegacy/spark:3.5.1
      nerdctl tag bitnamilegacy/spark:3.5.1 "${SPARK_IMAGE}"
    fi
  fi
}

sync_nifi_kafka_flow() {
  echo "[Sync] Waiting for NiFi REST API (https://127.0.0.1:${NIFI_WEB_PORT}/nifi-api)..."
  for _ in $(seq 1 30); do
    if curl -k -s -o /dev/null "https://127.0.0.1:${NIFI_WEB_PORT}/nifi-api/access/config"; then
      break
    fi
    sleep 2
  done

  python3 - << 'PYEOF'
import json, os, ssl, time, urllib.parse, urllib.request

ctx = ssl._create_unverified_context()
port = os.environ.get("NIFI_WEB_PORT", "8090")
base = f"https://127.0.0.1:{port}/nifi-api"
bootstrap = os.environ.get("KAFKA_BOOTSTRAP_SERVERS", "nifi-kafka:9092")
topic = os.environ.get("KAFKA_NORMALIZED_TOPIC", "logs.normalized")

try:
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
except Exception as e:
    print(f"[Sync][WARN] NiFi API 토큰 발급 대기/실패: {e}")
    raise SystemExit(0)

headers = {"Authorization": f"Bearer {token}", "Content-Type": "application/json"}

def api(method: str, path: str, payload: dict | None = None) -> dict:
    data = json.dumps(payload).encode("utf-8") if payload is not None else None
    req = urllib.request.Request(f"{base}{path}", data=data, headers=headers, method=method)
    with urllib.request.urlopen(req, context=ctx) as resp:
        raw = resp.read().decode("utf-8")
        return json.loads(raw) if raw else {}

root_flow = api("GET", "/flow/process-groups/root")["processGroupFlow"]["flow"]
pgs = root_flow.get("processGroups", [])
if not pgs:
    import uuid
    from pathlib import Path
    flow_file = Path("pipelines/CloudWatch_CEF_Normalizer_NiFi2.13.0.json")
    if not flow_file.exists():
        print("[Sync][WARN] Default pipeline JSON not found; skipping.")
        raise SystemExit(0)
    boundary = f"----ZeroLogBoundary{uuid.uuid4().hex}"
    fields = {
        "groupName": "CloudWatch-CEF-Normalizer-PG",
        "positionX": "0.0",
        "positionY": "0.0",
        "clientId": str(uuid.uuid4()),
    }
    body = bytearray()
    for k, v in fields.items():
        body.extend(f"--{boundary}\r\nContent-Disposition: form-data; name=\"{k}\"\r\n\r\n{v}\r\n".encode("utf-8"))
    body.extend(
        f"--{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"{flow_file.name}\"\r\n"
        f"Content-Type: application/json\r\n\r\n".encode("utf-8")
    )
    body.extend(flow_file.read_bytes())
    body.extend(f"\r\n--{boundary}--\r\n".encode("utf-8"))
    req = urllib.request.Request(
        f"{base}/process-groups/root/process-groups/upload",
        data=bytes(body),
        headers={
            "Authorization": f"Bearer {token}",
            "Content-Type": f"multipart/form-data; boundary={boundary}",
        },
        method="POST",
    )
    with urllib.request.urlopen(req, context=ctx) as resp:
        uploaded = json.loads(resp.read().decode("utf-8"))
    pg_id = uploaded["id"]
    print(f"[Sync][INIT] Auto-uploaded pipeline JSON -> Process Group id={pg_id}")
    api("PUT", f"/flow/process-groups/{pg_id}/controller-services", {"id": pg_id, "state": "ENABLED"})
    time.sleep(3)
    api("PUT", f"/flow/process-groups/{pg_id}", {"id": pg_id, "state": "RUNNING"})
    pgs = [{"id": pg_id}]

pg_id = pgs[0]["id"]
flow = api("GET", f"/flow/process-groups/{pg_id}")["processGroupFlow"]["flow"]
pubs = [p for p in flow["processors"] if "PublishKafka" in p["component"]["type"]]
if not pubs:
    print("[Sync] PublishKafka processor not found; skipping.")
    raise SystemExit(0)

cs_ids = set()
for pub in pubs:
    cs_id = pub["component"]["config"]["properties"].get("Kafka Connection Service")
    if cs_id:
        cs_ids.add(cs_id)

for cs_id in cs_ids:
    cs = api("GET", f"/controller-services/{cs_id}")
    if cs["component"]["state"] != "DISABLED":
        api("PUT", f"/controller-services/{cs_id}/run-status", {"revision": {"version": cs["revision"]["version"]}, "state": "DISABLED"})
        for _ in range(15):
            if api("GET", f"/controller-services/{cs_id}")["component"]["state"] == "DISABLED":
                break
            time.sleep(1)
    cs = api("GET", f"/controller-services/{cs_id}")
    upd_cs = api("PUT", f"/controller-services/{cs_id}", {
        "revision": {"version": cs["revision"]["version"]},
        "component": {
            "id": cs_id,
            "properties": {
                "Bootstrap Servers": None,
                "bootstrap.servers": bootstrap,
                "security.protocol": "PLAINTEXT",
            },
        },
    })
    api("PUT", f"/controller-services/{cs_id}/run-status", {"revision": {"version": upd_cs["revision"]["version"]}, "state": "ENABLED"})
    for _ in range(15):
        if api("GET", f"/controller-services/{cs_id}")["component"]["state"] == "ENABLED":
            break
        time.sleep(1)

for pub in pubs:
    pid = pub["id"]
    fresh_pub = api("GET", f"/processors/{pid}")
    if fresh_pub["component"]["state"] != "STOPPED":
        api("PUT", f"/processors/{pid}/run-status", {"revision": {"version": fresh_pub["revision"]["version"]}, "state": "STOPPED"})
        time.sleep(1)
    fresh_pub = api("GET", f"/processors/{pid}")
    cur_topic = fresh_pub["component"]["config"]["properties"].get("Topic Name", "")
    is_dlq = "dlq" in cur_topic.lower() or "dlq" in fresh_pub["component"]["name"].lower()
    props = {
        "Bootstrap Servers": None,
        "Character Set": None,
        "Delivery Guarantee": None,
        "Transactions Enabled": "false",
        "acks": "all",
    }
    if not is_dlq:
        props["Topic Name"] = topic
    upd_pub = api("PUT", f"/processors/{pid}", {
        "revision": {"version": fresh_pub["revision"]["version"]},
        "component": {
            "id": pid,
            "config": {
                "properties": props,
            },
        },
    })
    api("PUT", f"/processors/{pid}/run-status", {"revision": {"version": upd_pub["revision"]["version"]}, "state": "RUNNING"})
for proc in flow.get("processors", []):
    if "ConsumeKafka" in proc.get("component", {}).get("type", ""):
        cpid = proc["id"]
        cur = api("GET", f"/processors/{cpid}")
        if cur["component"]["state"] != "RUNNING":
            api("PUT", f"/processors/{cpid}/run-status", {"revision": {"version": cur["revision"]["version"]}, "state": "RUNNING"})
print(f"[Sync][OK] Kafka3ConnectionService({bootstrap}, PLAINTEXT) & {len(pubs)} PublishKafka(acks=all, topic={topic}) synchronized.")
PYEOF
}

case "${1:-}" in
  up)
    ensure_images
    iptables -t filter -N CNI-ADMIN 2>/dev/null || true
    nerdctl network inspect zerolog-nifi-net >/dev/null 2>&1 || nerdctl network create zerolog-nifi-net
    echo "[1/3] Starting data tier (${ES_IMAGE}, ${KIBANA_IMAGE}, ${KAFKA_IMAGE}, ${POSTGRES_IMAGE}, ${REDIS_IMAGE})..."
    compose_cmd -f "$DIR/data/nerdctl-compose.yml" up -d
    sleep 20
    for t in "${KAFKA_RAW_TRAIL_TOPIC}" "${KAFKA_RAW_WAF_TOPIC}" "${KAFKA_RAW_JUICE_TOPIC}" "${KAFKA_NORMALIZED_TOPIC}" "${KAFKA_ALERTS_TOPIC}" "${KAFKA_DLQ_PRE_TOPIC}" "${KAFKA_DLQ_POST_TOPIC}" "${KAFKA_RULES_CHANGED_TOPIC:-rules.changed}"; do
      nerdctl exec nifi-kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic "$t" --partitions 3 --replication-factor 1 --config retention.ms=86400000 >/dev/null 2>&1 || true
    done
    echo "[2/3] Starting app tier (${NIFI_IMAGE}, ${SPARK_IMAGE}, ${CONTROL_PLANE_IMAGE})..."
    compose_cmd -f "$DIR/app/nerdctl-compose.yml" up -d
    echo "[3/3] Starting dmz tier (${WAF_IMAGE}, ${FRONTEND_IMAGE}, ${GRAFANA_IMAGE}, ${FLUENTBIT_IMAGE})..."
    compose_cmd -f "$DIR/dmz/nerdctl-compose.yml" up -d
    sync_nifi_kafka_flow
    ;;
  sync-flow)
    sync_nifi_kafka_flow
    ;;
  down)
    compose_cmd -f "$DIR/dmz/nerdctl-compose.yml" down 2>/dev/null || true
    compose_cmd -f "$DIR/app/nerdctl-compose.yml" down 2>/dev/null || true
    compose_cmd -f "$DIR/data/nerdctl-compose.yml" down 2>/dev/null || true
    nerdctl network rm zerolog-nifi-net 2>/dev/null || true
    ;;
  *)
    echo "Usage: $0 {up|down|sync-flow}"
    exit 1
    ;;
esac
