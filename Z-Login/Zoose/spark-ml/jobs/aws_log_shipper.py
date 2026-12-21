from __future__ import annotations

import argparse
# --- Offline/Local sample mode (no AWS API / boto3 calls) ---
import os as _os, sys as _sys, json as _json
if _os.environ.get("AWS_OFFLINE", "0") == "1" or "--offline" in _sys.argv:
    _bootstrap = _os.environ.get("KAFKA_BOOTSTRAP", "nifi-kafka:9092")
    for _i, _a in enumerate(_sys.argv):
        if _a == "--bootstrap" and _i + 1 < len(_sys.argv):
            _bootstrap = _sys.argv[_i + 1]
    from kafka import KafkaProducer as _KP
    _prod = _KP(bootstrap_servers=_bootstrap, value_serializer=lambda v: _json.dumps(v, ensure_ascii=False).encode("utf-8"))
    _samples = [
        ("logs.raw.waf", {
            "timestamp": 1797422400000,
            "@timestamp": "2026-12-16T12:00:00Z",
            "tenant_id": "juice-shop",
            "log_type": "waf",
            "log_source": "aws-waf",
            "event": {"id": "offline-waf-001", "outcome": "failure"},
            "action": "BLOCK",
            "terminatingRuleId": "AWSManagedRulesSQLiRuleSet",
            "ruleId": "RULE-WAF-001",
            "httpRequest": {
                "clientIp": "203.0.113.77",
                "uri": "/rest/products/search",
                "country": "KR",
                "httpMethod": "GET",
            },
            "message": "AWS WAF blocked SQLi payload from 203.0.113.77",
        }),
        ("logs.raw.trail", {
            "eventVersion": "1.08",
            "eventTime": "2026-12-16T12:00:01Z",
            "eventSource": "cloudtrail.amazonaws.com",
            "eventName": "CreateAccessKey",
            "awsRegion": "ap-northeast-2",
            "sourceIPAddress": "198.51.100.77",
            "tenant_id": "aws-prod",
            "eventID": "offline-trail-001",
            "userIdentity": {"type": "IAMUser", "userName": "audit-test"}
        }),
    ]
    for _topic, _rec in _samples:
        _meta = _prod.send(_topic, _rec).get(timeout=10)
        print(f"[Zoose->Kafka][OFFLINE] topic={_topic} partition={_meta.partition} offset={_meta.offset}")
    _prod.flush()
    _prod.close()
    _sys.exit(0)
# -------------------------------------------------------------
from datetime import datetime, timezone
import json
import urllib.request
import uuid


def build_aws_waf_log(now_dt: datetime) -> dict:
    now_iso = now_dt.isoformat()
    epoch_ms = int(now_dt.timestamp() * 1000)
    event_id = f"waf-aws-{uuid.uuid4().hex[:8]}"
    cef = (
        f"CEF:0|AWS|WAF|2.0|RULE-WAF-001|SQL Injection Attempt|8|"
        f"rt={epoch_ms} src=203.0.113.77 act=BLOCK status=403 logType=waf tenantId=juice-shop "
        f"dpt=443 proto=TCP request=/rest/products/search ruleId=RULE-WAF-001"
    )
    return {
        "timestamp": epoch_ms,
        "@timestamp": now_iso,
        "tenant_id": "juice-shop",
        "log_type": "waf",
        "log_source": "aws-waf",
        "event": {"id": event_id, "outcome": "failure"},
        "action": "BLOCK",
        "terminatingRuleId": "AWSManagedRulesSQLiRuleSet",
        "ruleId": "RULE-WAF-001",
        "httpRequest": {
            "clientIp": "203.0.113.77",
            "uri": "/rest/products/search",
            "country": "KR",
            "httpMethod": "GET",
        },
        "message": "AWS WAF blocked SQLi payload from 203.0.113.77",
        "cef_raw": cef,
    }


def build_aws_cloudtrail_log(now_dt: datetime) -> dict:
    now_iso = now_dt.strftime("%Y-%m-%dT%H:%M:%SZ")
    epoch_ms = int(now_dt.timestamp() * 1000)
    event_id = f"ct-aws-{uuid.uuid4().hex[:8]}"
    cef = (
        f"CEF:0|AWS|CloudTrail|1.0|RULE-CT-002|IAM CreateAccessKey Denied|9|"
        f"rt={epoch_ms} src=198.51.100.42 act=CreateAccessKey status=403 logType=cloudtrail tenantId=aws-cloudtrail "
        f"errorCode=AccessDenied ruleId=RULE-CT-002"
    )
    return {
        "@timestamp": now_iso,
        "tenant_id": "aws-cloudtrail",
        "log_type": "cloudtrail",
        "log_source": "aws-cloudtrail",
        "eventID": event_id,
        "eventTime": now_iso,
        "eventSource": "iam.amazonaws.com",
        "eventName": "CreateAccessKey",
        "sourceIPAddress": "198.51.100.42",
        "errorCode": "AccessDenied",
        "ruleId": "RULE-CT-002",
        "message": "Unauthorized IAM CreateAccessKey attempt from 198.51.100.42",
        "cef_raw": cef,
    }


def post_json(url: str, payload: dict, headers: dict[str, str]) -> tuple[int, str]:
    body = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(url, data=body, headers=headers, method="POST")
    with urllib.request.urlopen(req, timeout=5) as resp:
        return resp.status, resp.read().decode("utf-8", errors="replace")


def produce_kafka(bootstrap: str, topic: str, payload: dict) -> None:
    from kafka import KafkaProducer  # type: ignore

    producer = KafkaProducer(
        bootstrap_servers=bootstrap.split(","),
        acks="all",
        value_serializer=lambda v: json.dumps(v, ensure_ascii=False).encode("utf-8"),
    )
    fut = producer.send(topic, value=payload)
    meta = fut.get(timeout=10)
    producer.flush()
    producer.close()
    print(f"[Zoose->Kafka] topic={topic} partition={meta.partition} offset={meta.offset}")


def main() -> None:
    parser = argparse.ArgumentParser(description="Zoose AWS WAF & CloudTrail Log Shipper")
    parser.add_argument("--target", choices=["nifi", "api", "kafka", "stdout"], default="stdout")
    parser.add_argument("--nifi-url", default="http://nifi-collector:8889/contentListener")
    parser.add_argument("--api-url", default="http://127.0.0.1:8080/api/v1/logs")
    parser.add_argument("--bootstrap", default="nifi-kafka:9092")
    args = parser.parse_args()

    now_dt = datetime.now(timezone.utc)
    records = [
        ("juice-shop", "zl_live_juiceshop_ingest_token_2026", "waf", "logs.raw.waf", build_aws_waf_log(now_dt)),
        ("aws-cloudtrail", "zl_live_ct_ingest_token_2026", "cloudtrail", "logs.raw.trail", build_aws_cloudtrail_log(now_dt)),
    ]

    for tenant, token, log_type, kafka_topic, rec in records:
        if args.target == "stdout":
            print(json.dumps(rec, ensure_ascii=False))
        elif args.target == "kafka":
            produce_kafka(args.bootstrap, kafka_topic, rec)
        elif args.target == "nifi":
            status, text = post_json(
                args.nifi_url,
                rec,
                {"Content-Type": "application/json", "X-Log-Type": log_type},
            )
            print(f"[Zoose->NiFi] type={log_type} status={status} body={text[:120]}")
        elif args.target == "api":
            status, text = post_json(
                args.api_url,
                rec,
                {
                    "Content-Type": "application/json",
                    "X-Tenant-ID": tenant,
                    "Authorization": f"Bearer {token}",
                    "X-Log-Type": log_type,
                },
            )
            print(f"[Zoose->API] type={log_type} status={status} body={text[:160]}")


if __name__ == "__main__":
    main()
