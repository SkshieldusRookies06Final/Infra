"""get-web-acl-for-resource의 결과(표준 입력)에서 차단하는 규칙이 주소 차단 목록뿐인지 본다."""
import json
import sys

prefix, acl, bad = sys.argv[1], json.load(sys.stdin).get("WebACL"), []
if not acl:
    sys.exit("FAIL ALB에 웹 ACL이 붙어 있지 않다")
if "Allow" not in acl["DefaultAction"]:
    bad.append("기본 동작이 허용이 아니다")

managed = blocking = 0
for r in acl["Rules"]:
    name = r["Name"]
    if "ManagedRuleGroupStatement" in r["Statement"]:
        managed += 1
        if "Count" not in r.get("OverrideAction", {}):
            bad.append(f"관리형 규칙이 세기가 아니다: {name}")
    elif "Block" in r.get("Action", {}):
        blocking += 1
        if not name.startswith(prefix):
            bad.append(f"차단 규칙의 이름이 {prefix}로 시작하지 않는다: {name}")
        if "IPSetReferenceStatement" not in r["Statement"]:
            bad.append(f"차단 규칙이 주소 목록이 아니다: {name}")
    elif "Count" not in r.get("Action", {}):
        bad.append(f"차단도 세기도 아닌 규칙: {name}")
if managed != 3:
    bad.append(f"관리형 규칙이 3개가 아니다: {managed}개")
if blocking != 1:
    bad.append(f"주소 차단 목록 규칙이 1개가 아니다: {blocking}개")

for b in bad:
    print("FAIL", b)
if bad:
    sys.exit(1)
print(f"PASS {acl['Name']}: 관리형 {managed}개 세기 · 차단은 {prefix} 규칙 하나")
