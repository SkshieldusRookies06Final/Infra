# G-10 하루 운영 절차 — 저녁 백업 · 아침 복원

**한눈에**

- 하는 일: 17:20에 백업하고 지운 환경을, 다음 날 09:30에 같은 이벤트와 알림으로 되살린다.
- 백업은 S3에 둔다. 노트북과 구글 클라우드에는 암호화한 사본만 둔다.
- 스크립트의 옵션과 시험은 [`scripts/backup/README.md`](../../../scripts/backup/README.md), 지켜야 할 규칙은 문서 레포의 `docs/spec/G-10_DailyCycle.md`가 정본이다.

| 하는 사람 | 맡는 것 |
|---|---|
| G-10 담당 | 수집기 중지 · 백업 확인 · 복원 · 확인 |
| 인프라 운영자(G-03) | `terraform apply` · `up.sh` · `down.sh` |
| G-04 담당 | 수집기 설치(아침, 복원이 끝난 뒤) |

## 먼저 맞추는 값
터미널을 열 때마다 한 번 붙여 넣는다. 아래 절차는 모두 이 값을 쓴다. 자기 PC에 맞게 고칠 것은 앞의 두 줄이다.

```bash
export INFRA="$HOME/Infra"                 # 이 저장소를 받은 폴더(feature/G-10-daily-cycle)
export INFRA_03="$HOME/Infra-g03/infra_03" # G-03 묶음의 infra_03 폴더. develop에 들어온 뒤에는 "$INFRA/infra_03"
export AWS_REGION=ap-northeast-2
export CLUSTER_NAME=zerolog-eks
export BACKUP_BUCKET=zerolog-backup-ap-northeast-2
cd "$INFRA" && aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER_NAME"
```

- 명령은 WSL이나 Git Bash에서 돌린다. 필요한 것: `aws` · `kubectl` · `python3`, 사본을 만들 때 `gpg`.
- 클러스터를 매일 새로 만들므로 `update-kubeconfig`도 매일 한다. 아침에는 클러스터가 뜬 뒤에 붙여 넣는다.

## 저녁 종료

| 때 | 순서 | 누가 | 할 일 | 넘어가도 되는 때 |
|---|---|---|---|---|
| 17:10 | 1 | G-10 담당 | 수집기를 멈춘다 | `collector-agent: inactive` |
| 17:15 | 2 | G-10 담당 | 운영자에게 종료해도 된다고 알리고 아래 3의 명령을 함께 보낸다 | 운영자가 그 명령으로 돌리겠다고 답했다 |
| 17:20 | 3 | 인프라 운영자 | 백업하고 지운다 | `[OK] 백업 완료`가 나오고 `과금 자원 0`으로 끝난다 |
| 끝난 뒤 | 4 | G-10 담당 | 백업을 확인한다 | 백업 시각이 오늘이고 건수가 0이 아니다 |
| 끝난 뒤 | 5 | G-10 담당 | 사본을 만든다(선택) | 암호를 풀어 파일 목록이 나온다 |

**1. 수집기 중지**
```bash
python3 scripts/backup/target_collector.py stop
```
Fluent Bit(G-24)을 설치한 날은 그것도 멈춘다. 멈추지 않으면 백업이 `로그가 계속 들어오거나 지연이 남아 있다`로 멈춘다.

**3. 백업하고 지우기** — Redmine 백업 → 관제 백업 → 로드밸런서 삭제 → `terraform destroy` 차례로 돈다.
```bash
BACKUP_SCRIPT="$INFRA/scripts/backup/02_backup_before_teardown.sh" bash "$INFRA_03/k8s/scripts/down.sh"
```
`SKIP_BACKUP=1`이나 `terraform destroy`를 바로 쓰면 백업 없이 지워진다. 쓰지 않는다.
백업이 실패하면 환경을 지우지 않고 멈춘다. 이때 Redmine은 이미 백업하고 내려간 상태다. 원인을 고친 뒤 같은 명령을 다시 돌린다.

**4. 백업 확인**
```bash
aws s3 cp "s3://$BACKUP_BUCKET/snapshots/latest.json" - | grep -E 'backup_id|es_doc_count|pg_alert_count'
```
`backup_id`는 UTC다. 한국 시각 17:20이면 `T0820…`이다. 그보다 이르면 오늘 저녁 백업이 없는 것이다.
이미 `terraform destroy`가 돌고 있으면 끊지 않는다. 지워진 것은 돌아오지 않고 남은 자원에 요금이 나온다.

**5. 암호화한 사본** — 원본 로그와 계정 정보가 들어 있다. 암호화하지 않은 채로 올리지 않는다.
```bash
umask 077
ID="$(aws s3 cp "s3://$BACKUP_BUCKET/snapshots/latest.json" - | python3 -c 'import json, sys; print(json.load(sys.stdin)["backup_id"])')"
mkdir -p ~/zerolog-copy && cd ~/zerolog-copy
aws s3 cp --recursive "s3://$BACKUP_BUCKET/snapshots/$ID/" "$ID/"
tar cz "$ID" | gpg --pinentry-mode loopback -c --cipher-algo AES256 -o "$ID.tar.gz.gpg"
gpg --pinentry-mode loopback -d "$ID.tar.gz.gpg" | tar tz   # 파일 셋이 나오면 된다
cd "$INFRA"
```
- `.gpg` 파일만 비공개 구글 클라우드 저장소에 올린다. 확인한 뒤 `~/zerolog-copy/`의 풀린 폴더는 지운다.
- 암호를 잃으면 되살릴 수 없다. 암호는 파일과 다른 곳에 둔다.
- Redmine 백업은 같은 버킷의 `redmine/`에 있고 이 사본에는 들어 있지 않다.

## 아침 기동

| 순서 | 누가 | 할 일 | 넘어가도 되는 때 |
|---|---|---|---|
| 1 | 인프라 운영자 | `terraform apply` → `up.sh` | `=== 완료`가 나온다 |
| 2 | G-10 담당 | 복원하고 건수를 맞춘다 | `[OK] 복원 완료` |
| 3 | G-10 담당 | 어제의 알림이 이어지는지 본다 | `[OK] 미종결 2건…` |
| 4 | G-10 담당 | 팀에 화면 주소를 알리고 G-04 담당에게 수집기를 켜도 된다고 알린다 | |

**수집기는 2가 끝난 뒤에 켠다.** 먼저 켜면 오늘 이벤트가 섞여 복원이 멈추거나 건수가 어긋난다.
**2가 끝나기 전에는 화면을 쓰지 않는다.** `up.sh`가 화면을 먼저 열기 때문에 그 사이의 화면은 비어 있다.

**1. 기동**
```bash
terraform -chdir="$INFRA_03/terraform/daily" apply
bash "$INFRA_03/k8s/scripts/up.sh"
```

**2. 복원**
```bash
ALERT_WRITER_REPLICAS=0 bash scripts/restore/04_restore_from_zero.sh
```
`ALERT_WRITER_REPLICAS=0`은 알림 저장 코드가 든 이미지가 배포되면 뺀다.

**3. 이어지는지 확인** — 시험 알림 4건은 `prepare`로 한 번 넣어 두면 백업에 계속 남는다.
```bash
bash scripts/verify/verify_open_alerts_continuity.sh check
```

**4. 화면 주소**
```bash
kubectl get ingress console -n zerolog-app -o 'jsonpath=https://{.status.loadBalancer.ingress[0].hostname}{"\n"}'
```

## 멈췄을 때

| 나온 말 | 뜻 | 할 일 |
|---|---|---|
| `로그가 계속 들어오거나 지연이 남아 있다` | 수집기가 아직 보내고 있다 | 저녁 1을 다시 하고 백업을 다시 돌린다 |
| `NiFi 큐에 N묶음이 남아 있다` | 적재하지 못한 로그가 있다 | 원인을 본다. 버려도 되는 것이면 저녁 3의 맨 앞에 `ALLOW_NIFI_QUEUE=1`을 붙인다. 남은 것은 사라진다 |
| `버킷에 닿지 않는다` | 권한이 없거나 버킷이 없다 | `aws sts get-caller-identity`로 계정을 본다 |
| `지금 연결된 클러스터가 …이 아니다` | 다른 클러스터에 붙어 있다 | [먼저 맞추는 값](#먼저-맞추는-값)을 다시 붙여 넣는다 |
| `알림이 이미 N건 있다` · `이벤트가 이미 있다` | 새 환경이 아니거나 수집기를 먼저 켰다 | 수집기를 멈추고 무엇이 들어왔는지 본 뒤 정한다. 복원하다 멈춘 환경이면 `RESUME=1` |
| `건수가 달라 서비스를 열지 않는다` | 복원한 건수가 백업과 다르다 | 원인을 고치고 `RESUME=1`로 복원한 다음 `FROM=11 up.sh`로 화면을 연다 |
| `백업 기록을 받지 못했다` | S3에 백업이 없다 | 정말 첫날일 때만 `FIRST_RUN=1` |

어제 백업이 잘못됐으면 다른 날의 백업으로 복원한다.
```bash
aws s3 ls "s3://$BACKUP_BUCKET/snapshots/"
MANIFEST_KEY=snapshots/<시각>/backup_manifest.json ALERT_WRITER_REPLICAS=0 bash scripts/restore/04_restore_from_zero.sh
```

## 복원 예행 — PC에서
쉬는 날이나 큰 변경 뒤에, 실제 백업이 복원되는지 PC의 Docker로 본다. 복원 스크립트를 그대로 돌리고 AWS에서는 백업을 읽기만 한다.
```bash
INFRA_03="$INFRA_03" MANIFEST_KEY=snapshots/<시각>/backup_manifest.json bash scripts/verify/rehearse_restore_local.sh
```
`[OK] 복원 예행 통과`가 나오면 된다. EKS의 기동 순서와 화면 · 작업 시작은 여기서 볼 수 없다.

## G-03이 바뀌면 고칠 곳

| 바뀐 것 | 고칠 곳 |
|---|---|
| VPC · 노드 · 서브넷 · 로드밸런서 | 없다. 백업과 복원은 `kubectl`로만 붙는다 |
| 클러스터 이름 · 리전 · 버킷 | [먼저 맞추는 값](#먼저-맞추는-값)의 줄 |
| 네임스페이스 · DB 이름과 계정 | 스크립트 앞에 `DATA_NS` · `APP_NS` · `PG_DB` · `PG_USER`를 준다. 굳어지면 스크립트 머리의 기본값을 바꾼다 |
| 파드 · 컨테이너 · 디플로이먼트 · Ingress 이름 | `02_backup_before_teardown.sh` · `04_restore_from_zero.sh`에서 그 이름을 찾아 바꾼다 |
| 관제 대상 EC2 이름 · 수집기 서비스 이름 | `TARGET_NAME` · `COLLECTOR_SERVICE`를 주거나 `target_collector.py`의 기본값을 바꾼다 |
| `up.sh` · `down.sh`의 옵션이나 순서 | 이 문서의 저녁 3 · 아침 1 |
| DB 테이블에 칸이 늘었다 | 없다. 덤프가 칸 이름으로 들어간다. 칸을 지우거나 이름을 바꾼 날은 복원이 멈추므로 맞춘 뒤 다시 돌린다 |

바꾼 뒤에는 AWS에 쓰기 전에 가짜 환경 시험을 돌린다. 결과는 [시험과 확인 기록](TEST-REPORT.md)에 적는다.
```bash
DOWN_SH="$INFRA_03/k8s/scripts/down.sh" bash scripts/backup/test_ops_backup_failure_keeps_environment.sh
bash scripts/restore/test_ops_restore_gate.sh
INFRA_03="$INFRA_03" bash scripts/verify/test_ops_open_alerts_continue_after_restore.sh   # PostgreSQL 실행 파일이 있어야 한다
```

## 정하지 못한 것
- **S3를 내릴 때 백업을 둘 곳** — G-10 담당과 인프라 운영자가 정한다. 정할 때까지 S3에 둔다. 같은 버킷에 Redmine 백업이 있고 Terraform 상태도 S3에 있어 버킷부터 지우지 않는다.
- **백업 버킷에 닿는 역할** — G-10 담당과 인프라 운영자가 정한다. 정할 때까지 같은 계정이면 버킷 정책이 막지 않는다.
- **복원 전에 화면이 열리는 것** — G-10 담당이 정한다. 정할 때까지 복원이 끝나기 전에는 화면을 쓰지 않는다.
