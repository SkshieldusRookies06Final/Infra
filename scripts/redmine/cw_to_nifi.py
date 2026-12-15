#!/usr/bin/env python3
import json
import os
import subprocess
import time
import urllib.error
import urllib.request


def resolve_nifi_ip() -> str:
    cmd = ["nerdctl", "inspect", "-f", "{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}", "nifi-collector"]
    res = subprocess.run(cmd, capture_output=True, text=True)
    ips = res.stdout.strip().split()
    return ips[0] if ips else ""


REGION = os.environ.get("AWS_REGION", "ap-northeast-2")
CURSOR_FILE = "/tmp/redmine_cw_nifi_cursors.json"
GROUPS = {
    "waf": os.environ.get("WAF_LOG_GROUP_NAME", "aws-waf-logs-redmine-eks"),
    "cloudtrail": os.environ.get("CLOUDTRAIL_LOG_GROUP_NAME", "/aws/cloudtrail/redmine-eks"),
}

if os.path.exists(CURSOR_FILE):
    with open(CURSOR_FILE, "r", encoding="utf-8") as f:
        cursors = json.load(f)
else:
    cursors = {k: int((time.time() - 3600) * 1000) for k in GROUPS}

while True:
    nifi_ip = os.environ.get("NIFI_COLLECTOR_IP") or resolve_nifi_ip()
    if not nifi_ip:
        print("[WAIT] nifi-collector 컨테이너 IP를 찾을 수 없습니다. 10초 후 재시도...", flush=True)
        time.sleep(10)
        continue

    nifi_url = f"http://{nifi_ip}:8889/contentListener"

    for log_type, group_name in GROUPS.items():
        cmd = [
            "aws", "logs", "filter-log-events",
            "--region", REGION,
            "--log-group-name", group_name,
            "--start-time", str(cursors[log_type] + 1),
            "--output", "json",
        ]
        res = subprocess.run(cmd, capture_output=True, text=True)
        if res.returncode != 0 or not res.stdout.strip():
            continue

        events = json.loads(res.stdout).get("events", [])
        for ev in events:
            msg = ev.get("message", "")
            ts = ev.get("timestamp", cursors[log_type])

            req = urllib.request.Request(
                nifi_url,
                data=msg.encode("utf-8"),
                headers={"Content-Type": "application/json", "X-Log-Type": log_type},
                method="POST",
            )
            try:
                with urllib.request.urlopen(req, timeout=5) as resp:
                    if resp.status == 200:
                        if ts > cursors[log_type]:
                            cursors[log_type] = ts
                            with open(CURSOR_FILE, "w", encoding="utf-8") as f:
                                json.dump(cursors, f)
                        print(f"[{log_type}] ts={ts} -> {nifi_url} HTTP {resp.status}", flush=True)
            except urllib.error.URLError as e:
                print(f"[RETRY] {nifi_url} 전송 실패 ({e.reason}) - 다음 주기에 재전송", flush=True)
                break

    time.sleep(10)
