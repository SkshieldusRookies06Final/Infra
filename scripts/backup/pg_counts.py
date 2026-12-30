"""pg_restore가 풀어 쓴 SQL에서 테이블마다의 행 수와 알림 상태별 건수를 센다."""
import json
import re
import sys

COPY = re.compile(r"^COPY (\S+) \((.*)\) FROM stdin;$")
tables, statuses, name, col = {}, {}, None, None

with open(sys.argv[1], encoding="utf-8", newline="\n") as f:
    for line in f:
        line = line.rstrip("\n")
        if name is None:
            m = COPY.match(line)
            if m:
                name = m[1]
                tables[name] = 0
                cols = [c.strip() for c in m[2].split(",")]
                col = cols.index("status") if name == "alert.alerts" else None
        elif line == "\\.":
            name = None
        else:
            tables[name] += 1
            if col is not None:
                s = line.split("\t")[col]
                statuses[s] = statuses.get(s, 0) + 1

if name is not None or "alert.alerts" not in tables:
    sys.exit("덤프가 끊겼거나 alert.alerts가 없다")
json.dump({"tables": tables, "alerts_by_status": statuses}, sys.stdout)
