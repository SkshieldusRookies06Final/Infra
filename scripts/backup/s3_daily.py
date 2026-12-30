#!/usr/bin/env python3
"""S3를 운영 시간에만 두기 위한 도구(ADR-183). 백업 버킷만 다룬다. Terraform 상태 버킷은 다루지 않는다.

  copy    버킷의 파일을 모두 내려받아 S3와 대조한다
  delete  사본이 S3와 같을 때만, 이전 판까지 지우고 버킷도 지운다. 버킷 이름을 물어본다
  up      다시 만든 빈 버킷에 사본을 올리고 대조한다

KEEP_DIR   사본을 둘 폴더(기본 ~/zerolog-s3-keep)
KEEP_DIR2  사본을 하나 더 둘 폴더(선택)
"""
import hashlib
import json
import os
import pathlib
import shutil
import sys

BUCKET = os.environ.get("BACKUP_BUCKET", "zerolog-backup-ap-northeast-2")
REGION = os.environ.get("AWS_REGION", "ap-northeast-2")
KEEP = pathlib.Path(os.environ.get("KEEP_DIR") or pathlib.Path.home() / "zerolog-s3-keep")
ROOTS = [KEEP] + ([pathlib.Path(os.environ["KEEP_DIR2"])] if os.environ.get("KEEP_DIR2") else [])
LIST = "_KEEP.json"  # 사본의 파일 이름과 해시
NEEDED = ("snapshots/latest.json", "redmine/latest.txt")


def client():
    try:
        import botocore.session as session
    except ImportError:
        try:
            import awscli.botocore.session as session
        except ImportError:
            stop("python3에 botocore가 없다. pip install botocore")
    return session.get_session().create_client("s3", region_name=REGION)


def stop(message):
    sys.exit("[중단] " + message)


def pages(s3, op, key):
    for page in s3.get_paginator(op).paginate(Bucket=BUCKET):
        yield from page.get(key, [])


def exists(s3):
    try:
        s3.head_bucket(Bucket=BUCKET)
        return True
    except Exception as e:
        code = getattr(e, "response", {}).get("ResponseMetadata", {}).get("HTTPStatusCode")
        if code == 404:
            return False
        stop(f"버킷을 볼 수 없다({code or type(e).__name__}). 로그인과 권한을 본다")


def digest(stream):
    h = hashlib.sha256()
    for chunk in iter(lambda: stream.read(1 << 20), b""):
        h.update(chunk)
    return h.hexdigest()


def digest_file(path):
    with open(path, "rb") as f:
        return digest(f)


def path_of(root, key):
    path = (root / key).resolve()
    if root.resolve() not in path.parents:
        stop("폴더 밖을 가리키는 파일 이름이다: " + key)
    return path


def keys(s3):
    return sorted(o["Key"] for o in pages(s3, "list_objects_v2", "Contents") if not o["Key"].endswith("/"))


def local(root):
    return sorted(p.relative_to(root).as_posix() for p in root.rglob("*") if p.is_file() and p.name != LIST)


def check(s3, roots):
    """S3를 다시 읽어 사본과 견준다. 파일마다 해시를 돌려준다."""
    found = {}
    for key in keys(s3):
        found[key] = digest(s3.get_object(Bucket=BUCKET, Key=key)["Body"])
        for root in roots:
            path = path_of(root, key)
            if not path.is_file() or digest_file(path) != found[key]:
                stop(f"사본이 S3와 다르다: {path}")
    for key in NEEDED:
        if key not in found:
            stop(f"S3에 {key}이 없다. 백업이 끝났는지 본다")
    return found


def copy(s3):
    if not exists(s3):
        stop("버킷이 없다")
    for key in keys(s3):
        first = path_of(KEEP, key)
        first.parent.mkdir(parents=True, exist_ok=True)
        with open(first, "wb") as f:
            shutil.copyfileobj(s3.get_object(Bucket=BUCKET, Key=key)["Body"], f)
        for root in ROOTS[1:]:
            path = path_of(root, key)
            path.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(first, path)
    found = check(s3, ROOTS)
    for root in ROOTS:
        extra = sorted(set(local(root)) - set(found))
        if extra:
            stop(f"S3에 없는 파일이 사본 폴더에 있다: {root}/{extra[0]}. 어느 날의 것인지 보고 옮긴다")
    for root in ROOTS:
        (root / LIST).write_text(json.dumps(found, indent=1), encoding="utf-8")
    latest = json.loads((KEEP / "snapshots/latest.json").read_text(encoding="utf-8"))
    counts = latest.get("counts", {})
    print(f"마지막 백업 {latest.get('backup_id')} · 이벤트 {counts.get('es_doc_count')} · 알림 {counts.get('pg_alert_count')}")
    print("마지막 Redmine 백업", (KEEP / "redmine/latest.txt").read_text(encoding="utf-8").strip())
    print(f"[OK] 사본 대조 완료: 파일 {len(found)}개 · {', '.join(str(r) for r in ROOTS)}")


def delete(s3):
    if not exists(s3):
        print("[OK] 버킷이 이미 없다")
        return
    for root in ROOTS:
        if not (root / LIST).is_file():
            stop(f"copy를 먼저 끝낸다: {root}")
    found = check(s3, ROOTS)
    print(f"사본 {len(found)}개가 S3와 같다. 지우면 S3에서는 되돌릴 수 없다.")
    if input(f"지우려면 버킷 이름({BUCKET})을 입력한다: ").strip() != BUCKET:
        stop("이름이 다르다. 아무것도 지우지 않았다")
    count = 0
    for kind in ("Versions", "DeleteMarkers"):
        for v in list(pages(s3, "list_object_versions", kind)):
            s3.delete_object(Bucket=BUCKET, Key=v["Key"], VersionId=v["VersionId"])
            count += 1
    for u in list(pages(s3, "list_multipart_uploads", "Uploads")):
        s3.abort_multipart_upload(Bucket=BUCKET, Key=u["Key"], UploadId=u["UploadId"])
    s3.delete_bucket(Bucket=BUCKET)
    s3.get_waiter("bucket_not_exists").wait(Bucket=BUCKET)
    print(f"[OK] 이전 판까지 {count}개와 버킷을 지웠다")


def up(s3):
    if not (KEEP / LIST).is_file():
        stop(f"사본이 없다: {KEEP}")
    kept = json.loads((KEEP / LIST).read_text(encoding="utf-8"))
    if local(KEEP) != sorted(kept):
        stop("사본의 파일 목록이 받을 때와 다르다")
    for key, value in kept.items():
        if digest_file(path_of(KEEP, key)) != value:
            stop("사본이 받을 때와 다르다: " + key)
    if not exists(s3):
        stop("버킷이 없다. terraform/backup-s3를 먼저 적용한다")
    if keys(s3):
        stop("버킷이 비어 있지 않다. 새 백업을 덮을 수 있어 올리지 않는다")
    # latest는 맨 뒤에 올린다. 중간에 멈추면 복원이 옛 백업을 최신으로 읽지 않는다
    for key in sorted(kept, key=lambda k: (k in NEEDED, k)):
        with open(path_of(KEEP, key), "rb") as f:
            s3.put_object(Bucket=BUCKET, Key=key, Body=f, ServerSideEncryption="AES256")
    check(s3, [KEEP])
    print(f"[OK] {len(kept)}개를 올리고 대조했다")


COMMANDS = {"copy": copy, "delete": delete, "up": up}

if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in COMMANDS:
        sys.exit("쓰는 법: python3 scripts/backup/s3_daily.py copy|delete|up")
    os.umask(0o077)
    COMMANDS[sys.argv[1]](client())
