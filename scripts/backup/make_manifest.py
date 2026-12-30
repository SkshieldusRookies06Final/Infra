"""복원이 대조할 건수와 파일의 해시를 적는다. 현재 폴더의 파일을 읽는다."""
import hashlib
import json
import os
import sys

ts, bucket, prefix = sys.argv[1:4]


def artifact(name):
    h = hashlib.sha256()
    with open(name, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return {"key": f"{prefix}/{name}", "bytes": os.path.getsize(name), "sha256": h.hexdigest()}


pg, es = json.load(open("pg.json")), json.load(open("es.json"))
json.dump({
    "version": 2,
    "backup_id": ts,
    "bucket": bucket,
    "redis_backed_up": False,
    "counts": {
        "es_doc_count": sum(es["indices"].values()),
        "es_by_index": es["indices"],
        "pg_alert_count": pg["tables"]["alert.alerts"],
        "pg_alerts_by_status": pg["alerts_by_status"],
        "pg_by_table": pg["tables"],
    },
    "artifacts": {"postgres": artifact("zerolog.dump"), "elasticsearch": artifact("events.ndjson.gz")},
}, sys.stdout, indent=2, ensure_ascii=False)
