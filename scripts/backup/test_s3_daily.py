"""s3_daily.py 시험. 가짜 S3를 메모리에 두고 돌린다. AWS에 닿지 않는다.

python3 scripts/backup/test_s3_daily.py
"""
import contextlib
import io
import json
import os
import pathlib
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
work = pathlib.Path(tempfile.mkdtemp())
os.environ.update(KEEP_DIR=str(work / "a"), KEEP_DIR2=str(work / "b"))
os.environ.pop("BACKUP_BUCKET", None)
sys.path.insert(0, str(HERE))
sys.dont_write_bytecode = True
import s3_daily as t  # noqa: E402

failed = 0


class Missing(Exception):
    response = {"ResponseMetadata": {"HTTPStatusCode": 404}}


class S3:
    """버전 관리가 켜진 버킷 하나"""

    def __init__(self):
        self.versions, self.open, self.order = {}, True, []

    def put(self, key, body):
        self.versions.setdefault(key, []).append(body)
        self.order.append(key)

    def head_bucket(self, Bucket):
        if not self.open:
            raise Missing()

    def get_object(self, Bucket, Key):
        return {"Body": io.BytesIO(self.versions[Key][-1])}

    def put_object(self, Bucket, Key, Body, ServerSideEncryption):
        self.put(Key, Body.read())

    def delete_object(self, Bucket, Key, VersionId):
        self.versions[Key].remove(VersionId)

    def delete_bucket(self, Bucket):
        assert not any(self.versions.values()), "이전 판이 남아 있다"
        self.open = False

    def get_paginator(self, op):
        rows = {
            "list_objects_v2": {"Contents": [{"Key": k} for k, v in self.versions.items() if v]},
            "list_object_versions": {"Versions": [{"Key": k, "VersionId": b} for k, v in self.versions.items() for b in v]},
            "list_multipart_uploads": {},
        }[op]
        return type("P", (), {"paginate": lambda self, Bucket: [rows]})()

    def get_waiter(self, name):
        return type("W", (), {"wait": lambda self, Bucket: None})()


def run(command, s3, answer=""):
    out, stdin = io.StringIO(), sys.stdin
    sys.stdin = io.StringIO(answer + "\n")
    try:
        with contextlib.redirect_stdout(out):
            command(s3)
        return True, out.getvalue()
    except SystemExit as e:
        return False, str(e)
    finally:
        sys.stdin = stdin


def check(name, ok, note=""):
    global failed
    print("PASS" if ok else "FAIL", name, "" if ok else note)
    failed |= not ok


s3 = S3()
latest = json.dumps({"backup_id": "20270104T082000Z", "counts": {"es_doc_count": 7, "pg_alert_count": 4}}).encode()
for k, v in {"snapshots/1/zerolog.dump": b"d", "snapshots/latest.json": b"{}", "redmine/1/files.tar": b"f", "redmine/latest.txt": b"1\n"}.items():
    s3.put(k, v)
s3.put("snapshots/latest.json", latest)

ok, out = run(t.delete, s3, t.BUCKET)
check("사본이 없으면 지우지 않는다", not ok and s3.open, out)
ok, out = run(t.copy, s3)
check("받아서 대조하고 마지막 백업을 알려 준다", ok and "20270104T082000Z" in out and (work / "b/redmine/latest.txt").is_file(), out)
ok, out = run(t.delete, s3, "yes")
check("버킷 이름이 다르면 지우지 않는다", not ok and s3.open and s3.versions["snapshots/latest.json"], out)
(work / "b/redmine/1/files.tar").write_bytes(b"x")
ok, out = run(t.delete, s3, t.BUCKET)
check("사본 하나라도 다르면 지우지 않는다", not ok and s3.open, out)
run(t.copy, s3)
s3.put("snapshots/2/zerolog.dump", b"new")
ok, out = run(t.delete, s3, t.BUCKET)
check("받은 뒤 새 백업이 생겼으면 지우지 않는다", not ok and s3.open, out)
run(t.copy, s3)
ok, out = run(t.delete, s3, t.BUCKET)
check("사본이 같으면 이전 판과 버킷까지 지운다", ok and not s3.open, out)
ok, out = run(t.delete, s3, t.BUCKET)
check("이미 없으면 그대로 끝난다", ok, out)
ok, out = run(t.up, s3)
check("버킷이 없으면 올리지 않는다", not ok and "backup-s3" in out, out)

new = S3()
kept = (work / "a/snapshots/1/zerolog.dump").read_bytes()
(work / "a/snapshots/1/zerolog.dump").write_bytes(b"broken")
ok, out = run(t.up, new)
check("사본이 바뀌었으면 올리지 않는다", not ok and not new.versions, out)
(work / "a/snapshots/1/zerolog.dump").write_bytes(kept)
ok, out = run(t.up, new)
check("빈 버킷에 모두 올리고 latest는 맨 뒤다", ok and len(new.versions) == 5 and set(new.order[-2:]) == set(t.NEEDED), out)
check("올린 내용이 지우기 전과 같다", new.versions["snapshots/latest.json"] == [latest])
ok, out = run(t.up, new)
check("비어 있지 않은 버킷은 덮지 않는다", not ok and len(new.order) == 5, out)

bare = S3()
bare.put("redmine/latest.txt", b"1\n")
t.ROOTS, t.KEEP = [work / "c"], work / "c"
ok, out = run(t.copy, bare)
check("관제 백업이 없으면 끝내지 않는다", not ok and "snapshots/latest.json" in out, out)

print("모두 통과" if not failed else "실패")
sys.exit(failed)
