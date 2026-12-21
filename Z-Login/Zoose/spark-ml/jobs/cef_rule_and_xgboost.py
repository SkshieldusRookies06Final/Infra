from __future__ import annotations

from datetime import datetime, timezone
import json
import os
import re
from pathlib import Path

CEF_PATTERN = re.compile(
    r"^CEF:(?P<version>\d+)\|(?P<vendor>[^|]*)\|(?P<product>[^|]*)\|"
    r"(?P<dev_ver>[^|]*)\|(?P<sig_id>[^|]*)\|(?P<name>[^|]*)\|(?P<severity>[^|]*)\|(?P<ext>.*)$"
)

BASE_DIR = Path(__file__).resolve().parents[1]
SCHEMA_FILE = BASE_DIR / "schema" / "cef_spark_contract.json"


def load_contract() -> dict:
    if SCHEMA_FILE.exists():
        return json.loads(SCHEMA_FILE.read_text(encoding="utf-8"))
    return {
        "required_keys": ["rt", "src", "act", "status", "logType", "tenantId"],
        "recommended_keys": [],
        "optional_keys": [],
    }


def advance_pipeline_stage(
    record: dict,
    stage: str,
    status: str,
    component: str = "zoose-spark-ml",
    detail: str | None = None,
) -> dict:
    now_iso = datetime.now(timezone.utc).isoformat()
    pipeline = record.get("pipeline")
    if not isinstance(pipeline, dict):
        pipeline = {}

    trace = pipeline.get("trace")
    if not isinstance(trace, list):
        trace = []

    entry = {
        "stage": stage,
        "status": status,
        "component": component,
        "ts": now_iso,
    }
    if detail:
        entry["detail"] = detail

    trace.append(entry)
    pipeline["current_stage"] = stage
    pipeline["status"] = status
    pipeline["updated_by"] = component
    pipeline["updated_at"] = now_iso
    pipeline["trace"] = trace
    record["pipeline"] = pipeline
    return record


def evaluate_detection_rule(ext: dict) -> str | None:
    log_type = ext.get("logType", "").lower()
    act = ext.get("act", "")
    status = ext.get("status", "")
    if log_type == "waf" and (act == "BLOCK" or status == "403"):
        return "RULE-WAF-001"
    if log_type == "cloudtrail" and act in {"CreateAccessKey", "AttachUserPolicy", "PutBucketPolicy"}:
        return "RULE-CT-002"
    return ext.get("ruleId")


def parse_normalized_record(raw_msg: str, contract: dict | None = None) -> dict:
    """logs.normalized 토픽 메시지(ECS JSON 내부 cef_raw 또는 순수 CEF 문자열) 통합 파싱"""
    contract = contract or load_contract()
    text = raw_msg.strip()
    cef_line = text
    upstream_pipeline = None

    if text.startswith("{"):
        try:
            payload = json.loads(text)
            if isinstance(payload.get("pipeline"), dict):
                upstream_pipeline = payload["pipeline"]
            cef_line = payload.get("cef_raw", "")
            if not cef_line:
                return {"raw": raw_msg, "parsed": False, "reason": "MISSING_CEF_RAW_FIELD"}
        except json.JSONDecodeError:
            return {"raw": raw_msg, "parsed": False, "reason": "INVALID_JSON"}

    m = CEF_PATTERN.match(cef_line)
    if not m:
        return {"raw": raw_msg, "parsed": False, "reason": "INVALID_CEF_HEADER"}

    data = m.groupdict()
    ext_fields = {}
    for token in data.pop("ext").split():
        if "=" in token:
            k, v = token.split("=", 1)
            ext_fields[k] = v

    missing = [k for k in contract.get("required_keys", []) if k not in ext_fields]
    if missing:
        return {"raw": raw_msg, "parsed": False, "reason": f"MISSING_REQUIRED:{','.join(missing)}"}

    matched_rule = evaluate_detection_rule(ext_fields)
    data["extensions"] = ext_fields
    data["cef_raw"] = cef_line
    data["matched_rule"] = matched_rule
    data["parsed"] = True
    if upstream_pipeline is not None:
        data["pipeline"] = upstream_pipeline

    stage = "ALERTED" if matched_rule else "ML_SCORED"
    status = f"MATCHED:{matched_rule}" if matched_rule else "CLEAN"
    return advance_pipeline_stage(data, stage=stage, status=status, detail=f"logType={ext_fields.get('logType')}")


def run_kafka_stream(
    bootstrap: str,
    in_topic: str,
    out_topic: str,
    dlq_topic: str,
    max_messages: int = 0,
    timeout_ms: int = 10000,
) -> dict:
    """logs.normalized 소비 -> 규칙 평가 -> alerts.new 발행 (실패 시 logs.dlq.post-normalize 전달)"""
    from kafka import KafkaConsumer, KafkaProducer  # type: ignore

    contract = load_contract()
    consumer = KafkaConsumer(
        in_topic,
        bootstrap_servers=bootstrap.split(","),
        group_id=os.getenv("ZOOSE_CONSUMER_GROUP", "zoose-detect-engine"),
        auto_offset_reset="earliest",
        enable_auto_commit=True,
        consumer_timeout_ms=timeout_ms,
        value_deserializer=lambda b: b.decode("utf-8", errors="replace"),
    )
    producer = KafkaProducer(
        bootstrap_servers=bootstrap.split(","),
        acks="all",
        value_serializer=lambda v: json.dumps(v, ensure_ascii=False).encode("utf-8"),
        key_serializer=lambda k: k.encode("utf-8") if k else None,
    )

    stats = {"consumed": 0, "alerts": 0, "dlq": 0}
    try:
        for msg in consumer:
            stats["consumed"] += 1
            raw_val = msg.value
            try:
                res = parse_normalized_record(raw_val, contract)
                if not res.get("parsed"):
                    dlq_payload = {
                        "stage": "detect",
                        "reason": "RULE_ERROR",
                        "original": raw_val,
                    }
                    producer.send(dlq_topic, key="unknown", value=dlq_payload).get(timeout=10)
                    stats["dlq"] += 1
                elif res.get("matched_rule"):
                    ext = res.get("extensions", {})
                    rule_id = res["matched_rule"]
                    src = ext.get("src", "unknown")
                    alert_payload = {
                        "detection_id": f"{rule_id}:{src}:{ext.get('rt', '')}",
                        "matched_rules": [rule_id],
                        "rule_id": rule_id,
                        "group_key": src,
                        "severity": res.get("severity", "5"),
                        "occurred_at": ext.get("rt", datetime.now(timezone.utc).isoformat()),
                        "log_type": ext.get("logType", "unknown"),
                    }
                    producer.send(out_topic, key=f"{rule_id}:{src}", value=alert_payload).get(timeout=10)
                    stats["alerts"] += 1
            except Exception:
                dlq_payload = {"stage": "detect", "reason": "RULE_ERROR", "original": raw_val}
                producer.send(dlq_topic, key="unknown", value=dlq_payload).get(timeout=10)
                stats["dlq"] += 1

            if max_messages > 0 and stats["consumed"] >= max_messages:
                break
    finally:
        producer.flush()
        producer.close()
        consumer.close()
    return stats


if __name__ == "__main__":
    import argparse

    parser = argparse.ArgumentParser(description="Zoose CEF Rule & ML Engine")
    parser.add_argument("--consume", action="store_true", help="Consume logs.normalized from Kafka and publish alerts/DLQ")
    parser.add_argument("--max-messages", type=int, default=0, help="Stop after N messages (0=until timeout)")
    parser.add_argument("--timeout-ms", type=int, default=10000, help="Consumer poll timeout in ms")
    args = parser.parse_args()

    contract = load_contract()
    kafka_bootstrap = os.getenv("CORE_KAFKA_BOOTSTRAP", "host.docker.internal:9092")
    in_topic = os.getenv("NORMALIZED_INPUT_TOPIC", os.getenv("CEF_INPUT_TOPIC", "logs.normalized"))
    out_topic = os.getenv("ALERT_OUTPUT_TOPIC", "alerts.new")
    dlq_topic = os.getenv("DLQ_OUTPUT_TOPIC", os.getenv("KAFKA_DLQ_POST_TOPIC", "logs.dlq.post-normalize"))
    print(f"[Zoose-Spark] Contract v{contract.get('contract_version', '1.0.0')} | Kafka={kafka_bootstrap} | In={in_topic} -> Out={out_topic} | DLQ={dlq_topic}")

    if args.consume:
        result = run_kafka_stream(kafka_bootstrap, in_topic, out_topic, dlq_topic, args.max_messages, args.timeout_ms)
        print(f"[Zoose-Kafka] {json.dumps(result)}")
    else:
        for sample_path in [
            BASE_DIR / "samples" / "latest_cef_stream.log",
            BASE_DIR.parents[1] / "modern-dev" / "mock" / "cef_mock_logs.ndjson",
        ]:
            if sample_path.exists():
                lines = [ln for ln in sample_path.read_text(encoding="utf-8").splitlines() if ln.strip()]
                ok = sum(1 for ln in lines if parse_normalized_record(ln, contract)["parsed"])
                print(f"  [{sample_path.name}] 검증 통과: {ok}/{len(lines)}건")
