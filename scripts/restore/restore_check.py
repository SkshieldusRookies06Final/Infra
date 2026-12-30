"""복원이 쓰는 기록 파일 다루기. 현재 폴더의 manifest.json을 읽는다.

keys       받을 파일의 이름        sha        받은 파일의 해시 대조
sql        비울 테이블의 SQL       count-sql  복원 뒤 건수를 세는 SQL
compare    pg_actual.txt · es_actual.json을 기록과 대조(다르면 1)
"""
import hashlib
import json
import re
import sys

m = json.load(open("manifest.json", encoding="utf-8"))
if m.get("version") != 2:
    sys.exit("이 스크립트가 만든 백업이 아니다(version 2가 아님)")
counts, art, mode = m["counts"], m["artifacts"], sys.argv[1]
tables = counts["pg_by_table"]
IDENT = r'(?:[a-z_][a-z0-9_$]*|"(?:[^"]|"")+")'
for t in tables:
    if not re.fullmatch(rf"{IDENT}\.{IDENT}", t):
        sys.exit(f"테이블 이름이 이상하다: {t!r}")

if mode == "keys":
    print(art["postgres"]["key"])
    print(art["elasticsearch"]["key"])
elif mode == "sha":
    for name, a in (("zerolog.dump", art["postgres"]), ("events.ndjson.gz", art["elasticsearch"])):
        if hashlib.sha256(open(name, "rb").read()).hexdigest() != a["sha256"]:
            sys.exit(f"해시가 다르다: {name}")
elif mode == "sql":
    filled = [t for t, n in tables.items() if n]
    if filled:
        print(f"TRUNCATE {', '.join(filled)} CASCADE;")
elif mode == "count-sql":
    for t in tables:
        print(f"SELECT 'table', '{t}', count(*) FROM {t};")
    print("SELECT 'status', status, count(*) FROM alert.alerts GROUP BY status;")
elif mode == "compare":
    got, status = {}, {}
    for line in open("pg_actual.txt", encoding="utf-8"):
        kind, name, n = line.split()
        (got if kind == "table" else status)[name] = int(n)
    es, bad = json.load(open("es_actual.json")), []
    for t, n in tables.items():
        # 덤프에서 비어 있던 테이블은 오늘 초기화 파일이 넣은 행이 있을 수 있다. 알림은 늘 같아야 한다.
        if (n or t.startswith("alert.")) and got.get(t) != n:
            bad.append(f"{t}: 백업 {n} · 지금 {got.get(t)}")
    if status != counts["pg_alerts_by_status"]:
        bad.append(f"알림 상태: 백업 {counts['pg_alerts_by_status']} · 지금 {status}")
    if es != counts["es_by_index"]:
        bad.append(f"이벤트: 백업 {counts['es_doc_count']} · 지금 {sum(es.values())}")
    for b in bad:
        print("  [다름]", b)
    if bad:
        sys.exit(1)
    print(f"  같음: 이벤트 {counts['es_doc_count']}건 · 알림 {counts['pg_alert_count']}건 {status}")
else:
    sys.exit(f"모르는 동작: {mode}")
