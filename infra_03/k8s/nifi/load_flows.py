#!/usr/bin/env python3
"""NiFi 흐름 올리기 — 정규화(normalize.json) · 적재(load.json)

클러스터가 매일 새로 뜨므로 매일 한 번 돈다(up.sh → nifi/20-load-flows-job.yaml).
예전 nifi-ctl.sh(G-01-skeleton)와 같은 REST 순서:
  1) /access/token 으로 토큰
  2) /process-groups/root/process-groups/upload 로 흐름 정의 올리기(파라미터 컨텍스트도 같이 생긴다)
  3) 파라미터 덮어쓰기 — 환경 변수 P_<이름> 이 있으면 그 값(비밀 값 NIFI_DB_PASSWORD 포함)
  4) 컨트롤러 서비스 켜기 → 처리기 시작 (START=0 이면 올리기까지만)

같은 이름의 처리 그룹이 이미 있으면 올리지 않고 파라미터 · 켜기만 다시 한다(다시 돌려도 결과가 같다).
표준 라이브러리만 쓴다.
"""
import json
import os
import ssl
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid

NIFI_URL = os.environ.get("NIFI_URL", "https://nifi:8443").rstrip("/")
BASE = NIFI_URL + "/nifi-api"
USER = os.environ["NIFI_USERNAME"]
PASSWORD = os.environ["NIFI_PASSWORD"]
FLOW_DIR = os.environ.get("FLOW_DIR", "/flows")
FLOWS = os.environ.get("FLOWS", "normalize,load").split(",")
START = os.environ.get("START", "1") == "1"

# NiFi는 자체 서명 인증서를 스스로 만든다. 클러스터 안 호출이라 검증을 끈다.
CTX = ssl.create_default_context()
CTX.check_hostname = False
CTX.verify_mode = ssl.CERT_NONE


def log(msg):
    print(f"[load_flows] {msg}", flush=True)


def request(method, path, body=None, token=None, headers=None, raw=False):
    hdrs = dict(headers or {})
    data = None
    if body is not None:
        if isinstance(body, (bytes, bytearray)):
            data = body
        else:
            data = json.dumps(body).encode()
            hdrs.setdefault("Content-Type", "application/json")
    if token:
        hdrs["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(BASE + path, data=data, method=method, headers=hdrs)
    try:
        with urllib.request.urlopen(req, context=CTX, timeout=60) as resp:
            text = resp.read().decode()
    except urllib.error.HTTPError as e:
        raise SystemExit(f"{method} {path} -> {e.code}: {e.read().decode()[:500]}")
    if raw:
        return text
    return json.loads(text) if text else {}


def wait_nifi():
    for i in range(90):
        try:
            urllib.request.urlopen(BASE + "/access/config", context=CTX, timeout=5)
            return
        except urllib.error.HTTPError:
            return  # 2.x는 토큰 없이 401을 준다 — 응답이 오면 뜬 것
        except Exception:
            time.sleep(5)
    raise SystemExit("NiFi REST API가 7분 30초 안에 뜨지 않았다")


def get_token():
    form = urllib.parse.urlencode({"username": USER, "password": PASSWORD}).encode()
    return request("POST", "/access/token", form, headers={"Content-Type": "application/x-www-form-urlencoded"}, raw=True)


def find_group(token, name):
    groups = request("GET", "/process-groups/root/process-groups", token=token)["processGroups"]
    for g in groups:
        if g["component"]["name"] == name:
            return g["id"]
    return None


def upload(token, name, path, x):
    boundary = uuid.uuid4().hex
    with open(path, "rb") as f:
        content = f.read()
    parts = []
    for key, val in (("groupName", name), ("positionX", str(x)), ("positionY", "0"),
                     ("clientId", str(uuid.uuid4())), ("disconnectedNodeAcknowledged", "false")):
        parts.append(f"--{boundary}\r\nContent-Disposition: form-data; name=\"{key}\"\r\n\r\n{val}\r\n".encode())
    parts.append(
        f"--{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"{os.path.basename(path)}\"\r\n"
        f"Content-Type: application/json\r\n\r\n".encode() + content + b"\r\n")
    parts.append(f"--{boundary}--\r\n".encode())
    res = request("POST", "/process-groups/root/process-groups/upload", b"".join(parts), token=token,
                  headers={"Content-Type": f"multipart/form-data; boundary={boundary}"})
    return res["id"]


def override_parameters(token, pg_id):
    pg = request("GET", f"/process-groups/{pg_id}", token=token)
    ctx_ref = pg["component"].get("parameterContext")
    if not ctx_ref:
        log("  파라미터 컨텍스트 없음 - 건너뜀")
        return
    ctx_id = ctx_ref["id"]
    ctx = request("GET", f"/parameter-contexts/{ctx_id}", token=token)
    changes = []
    for p in ctx["component"]["parameters"]:
        param = p["parameter"]
        env_val = os.environ.get("P_" + param["name"])
        if env_val is None:
            continue
        changes.append({"parameter": {"name": param["name"], "value": env_val, "sensitive": param.get("sensitive", False)}})
        log(f"  {ctx['component']['name']}.{param['name']} 덮어씀" + (" (비밀 값)" if param.get("sensitive") else f" = {env_val}"))
    if not changes:
        return
    body = {"revision": ctx["revision"], "id": ctx_id, "component": {"id": ctx_id, "parameters": changes}}
    upd = request("POST", f"/parameter-contexts/{ctx_id}/update-requests", body, token=token)
    req_id = upd["request"]["requestId"]
    for _ in range(120):
        st = request("GET", f"/parameter-contexts/{ctx_id}/update-requests/{req_id}", token=token)["request"]
        if st.get("complete"):
            request("DELETE", f"/parameter-contexts/{ctx_id}/update-requests/{req_id}", token=token)
            if st.get("failureReason"):
                raise SystemExit(f"파라미터 덮어쓰기 실패: {st['failureReason']}")
            return
        time.sleep(1)
    raise SystemExit("파라미터 덮어쓰기가 2분 안에 끝나지 않았다")


def enable_and_start(token, pg_id):
    request("PUT", f"/flow/process-groups/{pg_id}/controller-services",
            {"id": pg_id, "state": "ENABLED", "disconnectedNodeAcknowledged": False}, token=token)
    # 켜지기를 기다린다(검증 실패한 서비스는 ENABLING에 머문다)
    for _ in range(60):
        svcs = request("GET", f"/flow/process-groups/{pg_id}/controller-services?includeAncestorGroups=false&includeDescendantGroups=true",
                       token=token)["controllerServices"]
        states = {s["component"]["name"]: s["component"]["state"] for s in svcs}
        if all(v == "ENABLED" for v in states.values()):
            break
        time.sleep(2)
    else:
        raise SystemExit(f"컨트롤러 서비스가 켜지지 않았다: {states}")
    log(f"  컨트롤러 서비스 {len(states)}개 켜짐")
    if START:
        request("PUT", f"/flow/process-groups/{pg_id}", {"id": pg_id, "state": "RUNNING", "disconnectedNodeAcknowledged": False}, token=token)
        log("  처리기 시작")


def main():
    wait_nifi()
    token = get_token()
    for i, name in enumerate(FLOWS):
        path = os.path.join(FLOW_DIR, f"{name}.json")
        pg_id = find_group(token, name)
        if pg_id:
            log(f"{name}: 이미 있음(id={pg_id}) - 올리기 건너뜀")
        else:
            pg_id = upload(token, name, path, i * 600)
            log(f"{name}: 올림(id={pg_id})")
        override_parameters(token, pg_id)
        enable_and_start(token, pg_id)
    log("끝")


if __name__ == "__main__":
    sys.exit(main())
