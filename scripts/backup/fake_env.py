#!/usr/bin/env python3
"""시험용 가짜 aws · kubectl · terraform · Elasticsearch. 실제 계정과 클러스터에 닿지 않는다.

FAKE 폴더의 state.json이 클러스터의 상태다. 부른 명령은 calls.log에 남는다.
FAKE_PG_BIN과 PGHOST를 주면 PostgreSQL 명령을 진짜로 돌리고, 없으면 state.json으로 흉내 낸다.
"""
import http.server
import json
import os
import re
import shutil
import subprocess
import sys

FAKE = os.environ["FAKE"]
STATE = os.path.join(FAKE, "state.json")
ME, ARGS = os.path.basename(sys.argv[0]), sys.argv[1:]
LINE = " ".join(ARGS)
BREAK = os.environ.get("BREAK", "")


def state():
    with open(STATE, encoding="utf-8") as f:
        return json.load(f)


def save(s):
    with open(STATE + ".tmp", "w", encoding="utf-8") as f:
        json.dump(s, f, ensure_ascii=False)
    os.replace(STATE + ".tmp", STATE)


def s3(url):
    return os.path.join(FAKE, "s3", url.replace("s3://", ""))


def aws():
    if "head-bucket" in LINE:
        sys.exit(255 if BREAK == "bucket" else 0)
    if "get-public-access-block" in LINE:
        on = BREAK != "public"
        print(json.dumps({"PublicAccessBlockConfiguration": {k: on for k in (
            "BlockPublicAcls", "IgnorePublicAcls", "BlockPublicPolicy", "RestrictPublicBuckets")}}))
    elif ARGS[:2] == ["s3", "cp"]:
        src, dst = ARGS[2], ARGS[3]
        if BREAK == "upload" and dst.endswith(".gz"):
            sys.exit(1)
        src, dst = (s3(p) if p.startswith("s3://") else p for p in (src, dst))
        if not os.path.exists(src):
            sys.exit(1)
        os.makedirs(os.path.dirname(dst) or ".", exist_ok=True)
        shutil.copyfile(src, dst)
        if BREAK == "truncated" and dst.endswith("zerolog.dump") and "s3" in dst:
            open(dst, "wb").close()
    elif "head-object" in LINE:
        a = dict(zip(ARGS[2::2], ARGS[3::2]))
        print(os.path.getsize(s3(f"{a['--bucket']}/{a['--key']}")))
    elif "length(" in LINE:
        print(0)


def fake_es(port):
    class H(http.server.BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def do(self):
            body = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode()
            s, p, code = state(), self.path, 200
            docs = s["es"]
            if p.startswith("/events-*/_search"):
                hits = [{"_index": i, "_id": k, "_source": v} for i, d in docs.items() for k, v in d.items()]
                shown = hits[:-1] if BREAK == "es" else hits
                out = {"_scroll_id": "1", "_shards": {"failed": 0}, "hits": {"total": {"value": len(hits)}, "hits": shown}}
            elif p == "/_search/scroll":
                out = {"_scroll_id": "1", "_shards": {"failed": 0}, "hits": {"hits": []}}
            elif p == "/_bulk":
                rows = [json.loads(x) for x in body.splitlines()]
                if BREAK == "es_lost":
                    rows = rows[:-2]
                for meta, src in zip(rows[::2], rows[1::2]):
                    docs.setdefault(meta["index"]["_index"], {})[meta["index"]["_id"]] = src
                save(s)
                bad = BREAK == "es_reject"
                out = {"errors": bad, "items": [{"index": {"error": "mapper_parsing_exception"} if bad else {}}]}
            elif p.startswith("/_cat/indices"):
                out = [{"index": i, "docs.count": str(len(d))} for i, d in docs.items()]
            elif p.startswith("/_index_template") and BREAK == "template":
                code, out = 404, {}
            else:
                out = {}
            data = json.dumps(out, ensure_ascii=False).encode()
            self.send_response(code)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        do_GET = do_POST = do_DELETE = do

    http.server.HTTPServer(("127.0.0.1", port), H).serve_forever()


def postgres(cmd):
    if BREAK == cmd[0]:
        sys.exit(1)
    if os.environ.get("FAKE_PG_BIN"):
        sys.exit(subprocess.call([os.path.join(os.environ["FAKE_PG_BIN"], cmd[0])] + cmd[1:]))
    s = state()
    if cmd[0] == "pg_dump":
        print("PGDMP" + json.dumps(s["pg"]))
    elif cmd[0] == "pg_restore":
        for t, rows in json.loads(sys.stdin.read()[5:]).items():
            print(f"COPY {t} (id, status) FROM stdin;")
            for r in rows:
                print("\t".join(r))
            print("\\.")
    else:
        sql = LINE.split(" -c ")[-1] if " -c SELECT" in LINE else sys.stdin.read()
        if "BEGIN;" in sql:
            if "COMMIT;" not in sql:
                return
            for t in re.findall(r"TRUNCATE (.*) CASCADE;", sql)[0].split(", "):
                s["pg"][t] = []
            for t, rows in re.findall(r"^COPY (\S+) .*?;\n(.*?)^\\\.$", sql, re.M | re.S):
                s["pg"][t] += [r.split("\t") for r in rows.splitlines()]
            if BREAK == "pg_lost":
                s["pg"]["alert.alerts"].pop()
            save(s)
            return
        for tag, t in re.findall(r"SELECT (?:'(table)', '\S+', )?count\(\*\) FROM (\S+?);?(?:\s|$)", sql):
            print((f"table {t} " if tag else "") + str(len(s["pg"].get(t, []))))
        if "GROUP BY status" in sql:
            st = [r[1] for r in s["pg"]["alert.alerts"]]
            for x in sorted(set(st)):
                print("status", x, st.count(x))


def kubectl():
    if ARGS[0] == "port-forward":
        fake_es(int(ARGS[-1].split(":")[0]))
    elif LINE.startswith("config current-context"):
        print(os.environ.get("CONTEXT", "arn:aws:eks:ap-northeast-2:000000000000:cluster/zerolog-eks"))
    elif ARGS[0] == "scale":
        s = state()
        s["replicas"][ARGS[1].split("/")[1]] = int(LINE.split("--replicas=")[1])
        save(s)
    elif LINE.startswith("delete ingress"):
        s = state()
        s["ingress"] = False
        save(s)
    elif LINE.startswith("get ns"):
        print("namespace/zerolog-app\nnamespace/zerolog-data")
    elif LINE.startswith("get deployment auth"):
        print("deployment.apps/auth")
    elif "kafka-get-offsets.sh" in LINE:
        s = state()
        if BREAK == "inflow":
            s["offset"] += 1
            save(s)
        print(f"logs.raw.trail:0:{s['offset']}")
    elif "kafka-consumer-groups.sh" in LINE:
        print("GROUP TOPIC PARTITION CURRENT-OFFSET LOG-END-OFFSET LAG CONSUMER-ID HOST CLIENT-ID")
        print("nifi-load logs.normalized 0 10 10 0 c /h c")
        if BREAK == "lag":
            print("nifi-normalize logs.raw.trail 0 - 7 - c /h c")
    elif "nifi-0" in LINE:
        print(json.dumps({"controllerStatus": {"flowFilesQueued": 8 if BREAK == "queue" else 0}}))
    elif "postgres-0" in LINE:
        postgres(ARGS[ARGS.index("--") + 1:])


if ME != "kubectl" or ARGS[0] != "port-forward":
    with open(os.path.join(FAKE, "calls.log"), "a", encoding="utf-8") as log:
        log.write(f"{ME} {LINE.splitlines()[0] if LINE else ''}\n")
if ME == "aws":
    aws()
elif ME == "kubectl":
    kubectl()
elif ME == "terraform" and "output" in ARGS:
    print("zerolog-eks" if ARGS[-1] == "cluster_name" else "vpc-control", end="")
