"""waf_alb.tf가 G-12 명세대로인지 글자로 본다. AWS와 terraform이 없어도 된다.

  python3 test_waf_alb_static.py                 이 폴더의 waf_alb.tf
  INFRA_03=<infra_03 폴더> python3 ...           G-03이 쓰는 사본과 같은지도 본다
"""
import os
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
SRC = (HERE / "waf_alb.tf").read_text(encoding="utf-8")
bad = 0


def check(name, ok):
    global bad
    print("PASS" if ok else "FAIL", name)
    bad |= not ok


def strip(text):
    return re.sub(r"(?m)(^|\s)(#|//).*$", "", text)


def blocks(text, head):
    """head로 시작하는 블록의 안쪽을 모두 돌려준다."""
    out = []
    for m in re.finditer(head + r"\s*\{", text):
        depth, i = 1, m.end()
        while depth and i < len(text):
            depth += {"{": 1, "}": -1}.get(text[i], 0)
            i += 1
        out.append(text[m.end():i - 1])
    return out


def one(kind, name=r"\w+"):
    found = blocks(TF, rf'resource\s+"{kind}"\s+"{name}"')
    return found[0] if len(found) == 1 else ""


def has(text, key, value):
    return re.search(rf"(?m)^\s*{key}\s*=\s*{re.escape(value)}\s*$", text) is not None


def default(var):
    b = blocks(TF, rf'variable\s+"{var}"')
    m = re.search(r'default\s*=\s*"([^"]*)"', b[0]) if b else None
    return m and m[1]


TF = strip(SRC)

lb, sg = one("aws_lb"), one("aws_security_group")
check("ALB: 인터넷 쪽 · 애플리케이션 · 퍼블릭 서브넷 둘을 받는다",
      has(lb, "internal", "false") and has(lb, "load_balancer_type", '"application"')
      and has(lb, "subnets", "var.target_public_subnet_ids"))
ingress = blocks(sg, "ingress")
check("ALB는 허용한 주소의 80만 받는다", len(ingress) == 1 and has(ingress[0], "cidr_blocks", "var.allowed_alb_cidrs")
      and has(ingress[0], "from_port", "80") and has(ingress[0], "to_port", "80")
      and has(lb, "security_groups", "[aws_security_group.target_alb.id]"))
check("허용 주소에 기본값이 없다(전체 공개로 뜨지 않는다)",
      "default" not in (blocks(TF, r'variable\s+"allowed_alb_cidrs"') or ["default"])[0])
check("대상은 관제 대상 EC2의 3000", has(one("aws_lb_target_group"), "port", "3000")
      and has(one("aws_lb_target_group_attachment"), "target_id", "var.target_ec2_id")
      and has(one("aws_lb_target_group_attachment"), "port", "3000"))

acl = one("aws_wafv2_web_acl")
rules = blocks(acl, "rule")
managed = [r for r in rules if "managed_rule_group_statement" in r]
others = [r for r in rules if r not in managed]
check("웹 ACL 이름 Login-acl(G-13 · G-04의 host)", re.search(r'(?m)^  name\s*=\s*"Login-acl"$', acl) is not None)
check("기본 동작은 허용", re.search(r"default_action\s*\{\s*allow\s*\{\}\s*\}", acl) is not None)
check("관리형 규칙은 정한 셋", sorted(re.findall(r'name\s*=\s*"(AWSManagedRules\w+)"', acl)) == [
    "AWSManagedRulesCommonRuleSet", "AWSManagedRulesKnownBadInputsRuleSet", "AWSManagedRulesSQLiRuleSet"])
check("관리형 규칙은 모두 세기", len(managed) == 3 and all(
    re.search(r"override_action\s*\{\s*count\s*\{\}\s*\}", r) and not re.search(r"\bblock\s*\{", r) for r in managed))
check("차단은 주소 목록 규칙 하나", len(others) == 1 and re.search(r"action\s*\{\s*block\s*\{\}\s*\}", others[0]) is not None
      and "aws_wafv2_ip_set.soc_blocklist.arn" in others[0])
check("차단 규칙의 이름은 soc-blocklist로 시작", default("collect_blocklist_rule_prefix") == "soc-blocklist"
      and len(others) == 1 and re.search(r'name\s*=\s*"\$\{var\.collect_blocklist_rule_prefix\}', others[0]) is not None)
check("웹 ACL이 ALB에 붙는다", has(one("aws_wafv2_web_acl_association"), "resource_arn", "aws_lb.target_alb.arn")
      and has(one("aws_wafv2_web_acl_association"), "web_acl_arn", "aws_wafv2_web_acl.target.arn"))
group = one("aws_cloudwatch_log_group")
check("로그 그룹 aws-waf-logs-soc · 7일", default("waf_log_group_name") == "aws-waf-logs-soc"
      and has(group, "name", "var.waf_log_group_name") and has(group, "retention_in_days", "7"))
check("웹 ACL의 로그가 그 그룹으로 간다", has(one("aws_wafv2_web_acl_logging_configuration"),
      "log_destination_configs", "[aws_cloudwatch_log_group.waf.arn]"))
check("매일 지울 수 있다(prevent_destroy · 삭제 보호 없음)",
      "prevent_destroy" not in TF and "enable_deletion_protection" not in TF and "skip_destroy" not in TF)

if os.environ.get("INFRA_03"):
    copy = Path(os.environ["INFRA_03"]) / "terraform/daily/modules/target-waf/main.tf"
    check("G-03의 사본과 같다", copy.is_file() and copy.read_text(encoding="utf-8").split() == SRC.split())
else:
    print("SKIP G-03의 사본과 같은지(INFRA_03을 주면 본다)")
sys.exit(bad)
