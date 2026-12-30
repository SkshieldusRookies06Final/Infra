"""events-* 문서를 모두 받아 한 줄에 하나씩 쓴다. 조회를 연 시점의 건수와 다르면 실패한다."""
import gzip
import json
import sys
import time
import urllib.request

base, out = sys.argv[1:3]


def call(method, path, body=None):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(base + path, data, {"Content-Type": "application/json"}, method=method)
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

res = call("POST", "/events-*/_search?scroll=5m",
           {"size": 1000, "sort": ["_doc"], "track_total_hits": True, "query": {"match_all": {}}})
if res["_shards"]["failed"]:
    sys.exit("읽지 못한 샤드가 있다")
total, indices = res["hits"]["total"]["value"], {}
with gzip.open(out, "wt", encoding="utf-8", newline="\n") as f:
    while res["hits"]["hits"]:
        for h in res["hits"]["hits"]:
            f.write(json.dumps({"_index": h["_index"], "_id": h["_id"], "_source": h["_source"]}, ensure_ascii=False) + "\n")
            indices[h["_index"]] = indices.get(h["_index"], 0) + 1
        res = call("POST", "/_search/scroll", {"scroll": "5m", "scroll_id": res["_scroll_id"]})
        if res["_shards"]["failed"]:
            sys.exit("읽지 못한 샤드가 있다")
call("DELETE", "/_search/scroll", {"scroll_id": [res["_scroll_id"]]})

if sum(indices.values()) != total:
    sys.exit(f"받은 문서 {sum(indices.values())}건이 조회 시점 {total}건과 다르다")
json.dump({"indices": indices}, sys.stdout)
