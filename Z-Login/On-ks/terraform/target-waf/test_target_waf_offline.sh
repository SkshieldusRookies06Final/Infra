#!/usr/bin/env bash
# test_ops_target_waf.sh가 잘못된 웹 ACL과 로그를 잡아내는지 본다. 가짜 aws · curl로 돌리므로 AWS에 닿지 않는다.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(mktemp -d)"
export T
trap 'rm -rf "${T:?}"' EXIT
mkdir "${T}/bin"
cat > "${T}/bin/curl" <<'C'
#!/usr/bin/env bash
printf '%s' "${CODE:-200}"
C
cat > "${T}/bin/aws" <<'A'
#!/usr/bin/env python3
import json
import os
import sys

line, bad = " ".join(sys.argv[1:]), os.environ.get("BREAK", "")


def managed(name, action="Count"):
    return {"Name": name, "Statement": {"ManagedRuleGroupStatement": {}}, "OverrideAction": {action: {}}}


def rule(name, action="Block", kind="IPSetReferenceStatement"):
    return {"Name": name, "Statement": {kind: {}}, "Action": {action: {}}}


if "describe-load-balancers" in line:
    if bad == "no_alb":
        sys.exit(254)
    print("arn:fake\tfake.example")
elif "get-web-acl-for-resource" in line:
    rules = [rule("other-ipv4" if bad == "name" else "soc-blocklist-ipv4",
                  kind="ByteMatchStatement" if bad == "kind" else "IPSetReferenceStatement"),
             managed("common", "None" if bad == "managed_block" else "Count"), managed("sqli"), managed("known-bad")]
    if bad == "extra_block":
        rules.append(rule("geo-block", kind="GeoMatchStatement"))
    if bad == "no_block":
        rules.pop(0)
    if bad == "two_managed":
        rules.pop()
    acl = {"Name": "Login-acl", "DefaultAction": {"Block" if bad == "default_block" else "Allow": {}}, "Rules": rules}
    print(json.dumps({} if bad == "no_acl" else {"WebACL": acl}))
elif "filter-log-events" in line:
    n = {"no_log": 0, "two_logs": 2}.get(bad, 1)
    print(json.dumps([json.dumps({"action": "BLOCK" if bad == "blocked" else "ALLOW"})] * n))
A
chmod +x "${T}/bin/"*
export PATH="${T}/bin:${PATH}" WAF_LOG_ARRIVE_SECONDS=1 SLEEP=1
BAD=0
run() { bash "${HERE}/test_ops_target_waf.sh" > "${T}/out" 2>&1; }
if run; then echo "PASS 정상이면 통과"; else echo "FAIL 정상인데 실패"; cat "${T}/out"; BAD=1; fi
for b in no_alb no_acl default_block managed_block two_managed name kind extra_block no_block no_log two_logs blocked; do
  if BREAK="${b}" run; then echo "FAIL 잡지 못함: ${b}"; BAD=1; else echo "PASS 잡아냄: ${b}"; fi
done
if CODE=502 run; then echo "FAIL 잡지 못함: 응답 502"; BAD=1; else echo "PASS 잡아냄: 응답 502"; fi
exit "${BAD}"
