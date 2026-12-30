"""관제 대상 EC2의 수집 에이전트를 멈추거나 켠다(SSM). 종료 순서의 첫 단계다.

  python3 target_collector.py status   상태만 본다
  python3 target_collector.py stop     멈춘다(백업 직전)
  python3 target_collector.py start    다시 켠다. 멈춘 자리부터 이어 읽는다

끝난 뒤의 상태가 바라던 것과 다르면 1로 끝난다. AWS CLI가 있으면 따로 설치할 것이 없다.
이름이 바뀌면 TARGET_NAME(EC2의 Name 태그) · COLLECTOR_SERVICE를 준다.
"""
import os
import re
import sys
import time

WANT = {"status": None, "stop": "inactive", "start": "active"}
if len(sys.argv) != 2 or sys.argv[1] not in WANT:
    sys.exit(__doc__)
mode = sys.argv[1]
region = os.environ.get("AWS_REGION", "ap-northeast-2")
target = os.environ.get("TARGET_NAME", "zerolog-target-ec2")
service = os.environ.get("COLLECTOR_SERVICE", "collector-agent")
if not re.fullmatch(r"[A-Za-z0-9@._-]+", service):
    sys.exit(f"[중단] 서비스 이름이 이상하다: {service!r}")

try:
    import botocore.session as session
except ModuleNotFoundError:
    import awscli.botocore.session as session  # AWS CLI v2가 품고 있는 같은 라이브러리

s = session.get_session()
found = [i["InstanceId"] for r in s.create_client("ec2", region_name=region).describe_instances(Filters=[
    {"Name": "tag:Name", "Values": [target]}, {"Name": "instance-state-name", "Values": ["running"]}])["Reservations"]
    for i in r["Instances"]]
if len(found) != 1:
    sys.exit(f"[중단] 떠 있는 {target}이 {len(found)}대다. 1대여야 한다")

commands = [] if mode == "status" else [f"systemctl {mode} {service}", "sleep 3"]
commands.append(f"systemctl is-active {service} || true")
ssm = s.create_client("ssm", region_name=region)
sent = ssm.send_command(InstanceIds=found, DocumentName="AWS-RunShellScript", Parameters={"commands": commands})
out = {"Status": "응답 없음", "StandardOutputContent": "", "StandardErrorContent": ""}
for _ in range(40):
    time.sleep(3)
    try:
        out = ssm.get_command_invocation(CommandId=sent["Command"]["CommandId"], InstanceId=found[0])
    except ssm.exceptions.InvocationDoesNotExist:
        continue
    if out["Status"] not in ("Pending", "InProgress", "Delayed"):
        break
now = (out["StandardOutputContent"].split() or ["알 수 없음"])[-1]
print(f"{service}: {now}")
if out["StandardErrorContent"].strip():
    print(out["StandardErrorContent"].strip(), file=sys.stderr)
if out["Status"] != "Success" or (WANT[mode] and now != WANT[mode]):
    sys.exit(f"[실패] {mode}가 되지 않았다(SSM {out['Status']})")
