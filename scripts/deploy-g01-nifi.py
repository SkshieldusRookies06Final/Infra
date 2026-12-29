#!/usr/bin/env python3
"""G-01 NiFi 2.13.0 최소 뼈대 흐름 배포 스크립트 (Infra-2 내부)."""
import json
import os
import ssl
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BASE = "https://127.0.0.1:8090/nifi-api"
CTX = ssl._create_unverified_context()

env = {}
for line in (ROOT / ".env").read_text(encoding="utf-8").splitlines():
    if "=" in line and not line.strip().startswith("#"):
        k, v = line.split("=", 1)
        env[k.strip()] = v.strip()

USERNAME = env.get("NIFI_SINGLE_USER_USERNAME", "admin")
PASSWORD = env.get("NIFI_SINGLE_USER_PASSWORD", "ZeroLogLocal123!")

NORMALIZE_PY = r'''
import json
from datetime import datetime, timezone
from org.apache.commons.io import IOUtils
from java.nio.charset import StandardCharsets
from org.apache.nifi.processor.io import StreamCallback

TOPIC_SRC = {
    "logs.raw.trail": "cloudtrail",
    "logs.raw.waf": "aws_waf",
    "logs.raw.juice": "web",
}

def now_iso():
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

def wrap_dlq(reason, src, topic, raw_text):
    return json.dumps({
        "error_code": reason,
        "source_type": src,
        "origin_topic": topic,
        "ingested_at": now_iso(),
        "raw": raw_text,
    })

class NormCallback(StreamCallback):
    def __init__(self, topic):
        self.topic = topic
        self.ok = False
        self.src = TOPIC_SRC.get(topic, "unknown")
        self.kkey = self.src

    def process(self, inp, out):
        raw_text = IOUtils.toString(inp, StandardCharsets.UTF_8)
        try:
            data = json.loads(raw_text)
        except Exception:
            out.write(wrap_dlq("PARSE_ERROR", self.src, self.topic, raw_text).encode("utf-8"))
            self.ok = False
            return

        if not isinstance(data, dict):
            out.write(wrap_dlq("PARSE_ERROR", self.src, self.topic, raw_text).encode("utf-8"))
            self.ok = False
            return

        if self.src == "cloudtrail":
            if "eventID" not in data or "eventTime" not in data or "eventSource" not in data:
                out.write(wrap_dlq("MISSING_REQUIRED", self.src, self.topic, raw_text).encode("utf-8"))
                self.ok = False
                return
            src_ip = data.get("sourceIPAddress", "")
            host = data.get("eventSource", "cloudtrail")
            self.kkey = src_ip if src_ip else host
            evt = {
                "event_id": str(data["eventID"]),
                "@timestamp": str(data["eventTime"]),
                "event_count": 1,
                "ingested_at": now_iso(),
                "source_type": "cloudtrail",
                "host": host,
                "event_name": str(data.get("eventName", "")),
                "src_ip": src_ip,
                "message": "cloudtrail " + str(data.get("eventName", "")),
                "raw": raw_text,
            }
        else:
            ts = data.get("@timestamp") or data.get("timestamp") or now_iso()
            host = str(data.get("host") or self.src)
            eid = str(data.get("event_id") or abs(hash(raw_text)))
            self.kkey = host
            evt = {
                "event_id": eid,
                "@timestamp": str(ts),
                "event_count": 1,
                "ingested_at": now_iso(),
                "source_type": self.src,
                "host": host,
                "message": self.src + " event",
                "raw": raw_text,
            }

        out.write(json.dumps(evt).encode("utf-8"))
        self.ok = True

ff = session.get()
if ff is not None:
    topic = ff.getAttribute("kafka.topic") or "logs.raw.trail"
    cb = NormCallback(topic)
    ff = session.write(ff, cb)
    ff = session.putAttribute(ff, "source_type", cb.src)
    ff = session.putAttribute(ff, "kafka.key", cb.kkey if cb.ok else cb.src)
    if cb.ok:
        session.transfer(ff, REL_SUCCESS)
    else:
        session.transfer(ff, REL_FAILURE)
'''

ES_PUT_PY = r'''
import json
from datetime import datetime, timedelta, timezone
from java.net import URL
from java.nio.charset import StandardCharsets
from org.apache.commons.io import IOUtils
from org.apache.nifi.processor.io import StreamCallback

KST = timezone(timedelta(hours=9))

def now_iso():
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

def wrap_dlq(reason, src, raw_text, detail=""):
    return json.dumps({
        "error_code": reason,
        "source_type": src,
        "detail": detail,
        "ingested_at": now_iso(),
        "raw": raw_text,
    })

class EsCallback(StreamCallback):
    def __init__(self, key_attr):
        self.key_attr = key_attr
        self.ok = False
        self.src = key_attr or "cloudtrail"

    def process(self, inp, out):
        raw_text = IOUtils.toString(inp, StandardCharsets.UTF_8)
        try:
            evt = json.loads(raw_text)
            if not isinstance(evt, dict) or "event_id" not in evt or "@timestamp" not in evt:
                raise ValueError("missing event_id or @timestamp")
            self.src = str(evt.get("source_type") or self.src)
            ts = str(evt["@timestamp"]).replace("Z", "+00:00")
            dt = datetime.fromisoformat(ts).astimezone(KST)
            idx = "events-" + dt.strftime("%Y.%m.%d")
            eid = str(evt["event_id"])
            url = URL("http://elasticsearch:9200/" + idx + "/_doc/" + eid)
            conn = url.openConnection()
            conn.setRequestMethod("PUT")
            conn.setConnectTimeout(5000)
            conn.setReadTimeout(10000)
            conn.setDoOutput(True)
            conn.setRequestProperty("Content-Type", "application/json")
            os_ = conn.getOutputStream()
            os_.write(raw_text.encode("utf-8"))
            os_.flush()
            os_.close()
            code = conn.getResponseCode()
            if code < 200 or code >= 300:
                raise RuntimeError("HTTP " + str(code))
            out.write(raw_text.encode("utf-8"))
            self.ok = True
        except Exception as e:
            out.write(wrap_dlq("INDEX_REJECTED", self.src, raw_text, str(e)).encode("utf-8"))
            self.ok = False

ff = session.get()
if ff is not None:
    cb = EsCallback(ff.getAttribute("kafka.key"))
    ff = session.write(ff, cb)
    ff = session.putAttribute(ff, "kafka.key", cb.src)
    if cb.ok:
        session.transfer(ff, REL_SUCCESS)
    else:
        session.transfer(ff, REL_FAILURE)
'''

def get_token():
    data = urllib.parse.urlencode({"username": USERNAME, "password": PASSWORD}).encode()
    req = urllib.request.Request(
        f"{BASE}/access/token",
        data=data,
        headers={"Content-Type": "application/x-www-form-urlencoded"},
    )
    with urllib.request.urlopen(req, context=CTX) as r:
        return r.read().decode().strip()

TOKEN = get_token()

def api(method, path, body=None):
    data = json.dumps(body).encode("utf-8") if body is not None else None
    req = urllib.request.Request(
        f"{BASE}{path}",
        data=data,
        method=method,
        headers={
            "Authorization": f"Bearer {TOKEN}",
            "Content-Type": "application/json",
        },
    )
    try:
        with urllib.request.urlopen(req, context=CTX) as r:
            txt = r.read().decode("utf-8")
            return json.loads(txt) if txt else {}
    except urllib.error.HTTPError as e:
        err = e.read().decode("utf-8", "replace")
        raise RuntimeError(f"{method} {path} -> {e.code}: {err}")

def create_cs(name, ctype, props):
    cs = api("POST", "/process-groups/root/controller-services", {
        "revision": {"version": 0},
        "component": {"name": name, "type": ctype, "properties": props},
    })
    return cs

def enable_cs(cs_id):
    cur = api("GET", f"/controller-services/{cs_id}")
    api("PUT", f"/controller-services/{cs_id}/run-status", {
        "revision": cur["revision"],
        "state": "ENABLED",
        "disconnectedNodeAcknowledged": False,
    })
    for _ in range(30):
        st = api("GET", f"/controller-services/{cs_id}")["component"]["state"]
        if st == "ENABLED":
            return
        time.sleep(0.5)
    raise RuntimeError(f"ControllerService {cs_id} 활성화 타임아웃")

def create_proc(name, ptype, x, y, props, auto_term=None):
    body = {
        "revision": {"version": 0},
        "component": {
            "name": name,
            "type": ptype,
            "position": {"x": x, "y": y},
            "config": {
                "properties": props,
                "autoTerminatedRelationships": auto_term or [],
            },
        },
    }
    return api("POST", "/process-groups/root/processors", body)

def connect(src_id, dst_id, rels):
    return api("POST", "/process-groups/root/connections", {
        "revision": {"version": 0},
        "component": {
            "source": {"id": src_id, "groupId": "root", "type": "PROCESSOR"},
            "destination": {"id": dst_id, "groupId": "root", "type": "PROCESSOR"},
            "selectedRelationships": rels,
        },
    })

def start_proc(pid):
    cur = api("GET", f"/processors/{pid}")
    api("PUT", f"/processors/{pid}/run-status", {
        "revision": cur["revision"],
        "state": "RUNNING",
        "disconnectedNodeAcknowledged": False,
    })

def main():
    existing = api("GET", "/flow/process-groups/root")["processGroupFlow"]["flow"]
    if existing.get("processors"):
        print("[SKIP] root 프로세스 그룹에 이미 프로세서가 있습니다.")
        return

    ca_pem = (ROOT / "infra" / "certs" / "ca.crt").read_text(encoding="utf-8")
    client_key_pem = (ROOT / "infra" / "certs" / "kafka.key").read_text(encoding="utf-8")
    client_crt_pem = (ROOT / "infra" / "certs" / "kafka.crt").read_text(encoding="utf-8")
    ssl_cs = create_cs(
        "G01-Kafka-SSLContext",
        "org.apache.nifi.ssl.PEMEncodedSSLContextProvider",
        {
            "Certificate Authorities Source": "PROPERTIES",
            "Certificate Authorities": ca_pem,
            "Private Key Source": "PROPERTIES",
            "Private Key": client_key_pem,
            "Certificate Chain": client_crt_pem,
        },
    )
    enable_cs(ssl_cs["id"])
    print("[OK] SSLContext 활성화:", ssl_cs["id"])

    kafka_cs = create_cs(
        "G01-Kafka3-SSL",
        "org.apache.nifi.kafka.service.Kafka3ConnectionService",
        {
            "bootstrap.servers": "kafka:9092",
            "security.protocol": "SSL",
            "SSL Context Service": ssl_cs["id"],
        },
    )
    enable_cs(kafka_cs["id"])
    print("[OK] Kafka3ConnectionService 활성화:", kafka_cs["id"])

    p_consume_raw = create_proc(
        "ConsumeRaw3",
        "org.apache.nifi.kafka.processors.ConsumeKafka",
        0, 0,
        {
            "Kafka Connection Service": kafka_cs["id"],
            "Group ID": "nifi-g01-raw",
            "Topic Format": "names",
            "Topics": "logs.raw.trail,logs.raw.waf,logs.raw.juice",
            "auto.offset.reset": "latest",
            "Processing Strategy": "FLOW_FILE",
        },
    )
    p_norm = create_proc(
        "NormalizeG01",
        "org.apache.nifi.processors.script.ExecuteScript",
        420, 0,
        {
            "Script Engine": "python",
            "Script Body": NORMALIZE_PY,
        },
    )
    p_pub_norm = create_proc(
        "PublishNormalized",
        "org.apache.nifi.kafka.processors.PublishKafka",
        840, -100,
        {
            "Kafka Connection Service": kafka_cs["id"],
            "Topic Name": "logs.normalized",
            "Kafka Key": "${kafka.key}",
            "Delivery Guarantee": "all",
        },
        auto_term=["success", "failure"],
    )
    p_pub_predlq = create_proc(
        "PublishPreDLQ",
        "org.apache.nifi.kafka.processors.PublishKafka",
        840, 140,
        {
            "Kafka Connection Service": kafka_cs["id"],
            "Topic Name": "logs.dlq.pre-normalize",
            "Kafka Key": "${source_type}",
            "Delivery Guarantee": "all",
        },
        auto_term=["success", "failure"],
    )

    p_consume_norm = create_proc(
        "ConsumeNormalized",
        "org.apache.nifi.kafka.processors.ConsumeKafka",
        0, 380,
        {
            "Kafka Connection Service": kafka_cs["id"],
            "Group ID": "nifi-g01-es",
            "Topic Format": "names",
            "Topics": "logs.normalized",
            "auto.offset.reset": "latest",
            "Processing Strategy": "FLOW_FILE",
        },
    )
    p_es_put = create_proc(
        "PutElasticsearchKST",
        "org.apache.nifi.processors.script.ExecuteScript",
        420, 380,
        {
            "Script Engine": "python",
            "Script Body": ES_PUT_PY,
        },
        auto_term=["success"],
    )
    p_pub_postdlq = create_proc(
        "PublishPostDLQ",
        "org.apache.nifi.kafka.processors.PublishKafka",
        840, 380,
        {
            "Kafka Connection Service": kafka_cs["id"],
            "Topic Name": "logs.dlq.post-normalize",
            "Kafka Key": "${kafka.key}",
            "Delivery Guarantee": "all",
        },
        auto_term=["success", "failure"],
    )

    connect(p_consume_raw["id"], p_norm["id"], ["success"])
    connect(p_norm["id"], p_pub_norm["id"], ["success"])
    connect(p_norm["id"], p_pub_predlq["id"], ["failure"])
    connect(p_consume_norm["id"], p_es_put["id"], ["success"])
    connect(p_es_put["id"], p_pub_postdlq["id"], ["failure"])

    for p in (p_consume_raw, p_norm, p_pub_norm, p_pub_predlq, p_consume_norm, p_es_put, p_pub_postdlq):
        start_proc(p["id"])
    print("[OK] G-01 최소 뼈대 프로세서 7개 시작 완료")

if __name__ == "__main__":
    main()
