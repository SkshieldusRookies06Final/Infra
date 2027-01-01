"""Juice Shop 컨테이너와 메타데이터 보호 설정이 G-12 명세대로인지 글자로 본다. Docker와 AWS가 없어도 된다.

  python3 test_juiceshop_static.py
  INFRA_03=<infra_03 폴더> python3 ...    G-03의 시작 스크립트에 든 같은 내용과 비교한다
"""
import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
bad = 0


def check(name, ok):
    global bad
    print("PASS" if ok else "FAIL", name)
    bad |= not ok


def strip(text):
    return "\n".join(x.rstrip() for x in text.replace("\r", "").splitlines() if x.strip() and not x.strip().startswith("#"))


compose = strip((ROOT / "target/juice-shop/docker-compose.yml").read_text(encoding="utf-8"))
deploy = strip((ROOT / "scripts/target/deploy_juiceshop.sh").read_text(encoding="utf-8"))

volumes = re.search(r"(?m)^    volumes:\n((?:      .*\n?)+)", compose)
check("호스트와 나누는 것은 로그 폴더 하나", volumes is not None
      and volumes[1].split() == ["-", "/var/log/juice-shop:/juice-shop/logs:rw"])
check("권한 상승 금지", "no-new-privileges:true" in compose)
check("특권 · 호스트 네트워크 · 추가 권한 · 장치를 쓰지 않는다",
      not re.search(r"privileged|network_mode|pid:|ipc:|cap_add|devices|docker\.sock|extra_hosts", compose))
check("환경 변수로 넘기는 것이 없다", "environment" not in compose and "env_file" not in compose)
check("여는 포트는 3000 하나", re.findall(r'- "([\d.:]+)"', compose) == ["3000:3000"])
check("메모리 · CPU 상한", "mem_limit:" in compose and "cpus:" in compose)
check("로그 폴더를 컨테이너 사용자(65532)가 쓸 수 있다", "chown 65532:65532 /var/log/juice-shop" in deploy
      and deploy.index("chown 65532") < deploy.index("docker compose"))
check("IMDSv2 강제 · 홉 한도 1", "--http-tokens required" in deploy and re.search(r"hop-limit 1(\s|$)", deploy) is not None)

if os.environ.get("INFRA_03"):
    ec2 = (Path(os.environ["INFRA_03"]) / "terraform/daily/target_ec2.tf").read_text(encoding="utf-8")
    m = re.search(r"<<'COMPOSE'\n(.*?)\n\s*COMPOSE\n", ec2, re.S)
    check("G-03의 컨테이너 설정과 같다", m is not None and strip(m[1]).split() == compose.split())
    check("G-03의 EC2도 IMDSv2 강제 · 홉 한도 1", re.search(r'http_tokens\s*=\s*"required"', ec2) is not None
          and re.search(r"(?m)http_put_response_hop_limit\s*=\s*1$", ec2) is not None)
else:
    print("SKIP G-03의 설정과 같은지(INFRA_03을 주면 본다)")
sys.exit(bad)
