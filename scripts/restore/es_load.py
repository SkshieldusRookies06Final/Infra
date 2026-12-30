"""events-* 복원. empty <주소>: 비어 있는지 · load <주소> <파일>: 넣기 · count <주소>: 색인마다의 문서 수"""
import gzip
import json
import sys
import time
import urllib.request

mode, base = sys.argv[1:3]


def call(method, path, data=None, kind="application/json"):
    req = urllib.request.Request(base + path, data, {"Content-Type": kind}, method=method)
    with urllib.request.urlopen(req, timeout=120) as r:
        return json.load(r)


for i in range(30):
    try:
        call("GET", "/")
        break
    except OSError:
        time.sleep(1)
else:
    sys.exit("Elasticsearch에 닿지 않는다")


def counts():
    call("POST", "/events-*/_refresh")
    return {i["index"]: int(i["docs.count"]) for i in call("GET", "/_cat/indices/events-*?format=json&h=index,docs.count")
            if int(i["docs.count"])}


def flush(lines):
    res = call("POST", "/_bulk", "".join(lines).encode("utf-8"), "application/x-ndjson")
    if res["errors"]:
        err = next(i["index"]["error"] for i in res["items"] if "error" in i["index"])
        sys.exit(f"거절된 문서가 있다: {json.dumps(err, ensure_ascii=False)[:300]}")


if mode == "empty":
    n = sum(counts().values())
    if n:
        sys.exit(f"이벤트가 {n}건 있다")
elif mode == "load":
    # 색인 틀이 없으면 필드 타입이 제멋대로 잡힌다. up.sh의 NiFi 단계가 올린다.
    call("GET", "/_index_template/events")
    buf, size = [], 0
    with gzip.open(sys.argv[3], "rt", encoding="utf-8") as f:
        for line in f:
            d = json.loads(line)
            item = (json.dumps({"index": {"_index": d["_index"], "_id": d["_id"]}}) + "\n"
                    + json.dumps(d["_source"], ensure_ascii=False) + "\n")
            buf.append(item)
            size += len(item)
            if size > 5_000_000:
                flush(buf)
                buf, size = [], 0
    if buf:
        flush(buf)
elif mode == "count":
    json.dump(counts(), sys.stdout)
else:
    sys.exit(f"모르는 동작: {mode}")
