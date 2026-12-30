# G-10 하루 운영 절차 — 저녁 백업 · 아침 복원

**한눈에**

- 하는 일: 17:20에 백업하고 지운 환경을, 다음 날 09:30에 같은 이벤트와 알림으로 되살린다.
- S3는 운영 시간에만 둔다(ADR-183). 저녁에 백업을 PC로 받고 버킷까지 지운다. 아침에 다시 만들어 올린다.
- **밤사이 백업은 G-10 담당 PC의 사본뿐이다.** 구글 클라우드에는 암호화한 사본만 둔다.
- 스크립트의 옵션과 시험은 [`scripts/backup/README.md`](../../../scripts/backup/README.md), 지켜야 할 규칙은 문서 레포의 `docs/spec/G-10_DailyCycle.md`가 정본이다.

| 하는 사람 | 맡는 것 |
|---|---|
| G-10 담당 | 수집기 중지 · 백업 확인 · 백업 버킷 내리기와 올리기 · 복원 · 확인 |
| 인프라 운영자(G-03) | `terraform apply` · `up.sh` · `down.sh` · Terraform 상태 버킷 |
| G-04 담당 | 수집기 설치(아침, 복원이 끝난 뒤) |

## 먼저 맞추는 값
터미널을 열 때마다 한 번 붙여 넣는다. 아래 절차는 모두 이 값을 쓴다. 자기 PC에 맞게 고칠 것은 앞의 두 줄이다.

```bash
export INFRA="$HOME/Infra"                 # 이 저장소를 받은 폴더(feature/G-10-daily-cycle)
export INFRA_03="$HOME/Infra-g03/infra_03" # G-03 묶음의 infra_03 폴더. develop에 들어온 뒤에는 "$INFRA/infra_03"
export AWS_REGION=ap-northeast-2
export CLUSTER_NAME=zerolog-eks
export BACKUP_BUCKET=zerolog-backup-ap-northeast-2
cd "$INFRA"
aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER_NAME"   # 클러스터가 떠 있을 때만
```

- 명령은 WSL이나 Git Bash에서 돌린다. 필요한 것: `aws` · `kubectl` · `terraform` · `python3`(botocore), 사본을 암호화할 때 `gpg`.
- 사본은 `~/zerolog-s3-keep`에 둔다. 저녁에 받은 PC에서 아침에 올린다. 다른 PC면 이 폴더를 먼저 옮긴다.
- 클러스터를 매일 새로 만들므로 `update-kubeconfig`도 매일 한다. 아침에는 클러스터가 뜬 뒤 마지막 줄만 한 번 더 돌린다.

## 저녁 종료

| 때 | 순서 | 누가 | 할 일 | 넘어가도 되는 때 |
|---|---|---|---|---|
| 17:10 | 1 | G-10 담당 | 수집기를 멈춘다 | `collector-agent: inactive` |
| 17:15 | 2 | G-10 담당 | 운영자에게 종료해도 된다고 알리고 아래 3의 명령을 함께 보낸다 | 운영자가 그 명령으로 돌리겠다고 답했다 |
| 17:20 | 3 | 인프라 운영자 | 백업하고 지운다 | `[OK] 백업 완료`가 나오고 `과금 자원 0`으로 끝난다 |
| 끝난 뒤 | 4 | G-10 담당 | 백업을 확인한다 | 백업 시각이 오늘이고 건수가 0이 아니다 |
| 끝난 뒤 | 5 | G-10 담당 | 백업을 PC로 받아 대조한다 | `[OK] 사본 대조 완료`이고 마지막 백업이 오늘 것이다 |
| 끝난 뒤 | 6 | G-10 담당 | 백업 버킷을 지운다 | `[OK] 이전 판까지 …개와 버킷을 지웠다` |
| 끝난 뒤 | 7 | 인프라 운영자 | 상태 파일을 받고 상태 버킷을 지운다 | S3 버킷이 0개다 |
| 끝난 뒤 | 8 | G-10 담당 | 사본을 암호화해 하나 더 둔다 | 암호를 풀어 파일 목록이 나온다 |

17:20에 시작하면 7까지 17:30을 넘길 수 있다. 시작 시각은 [정하지 못한 것](#정하지-못한-것)에 있다.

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

**5 · 6. 백업을 받고 버킷 지우기** — `down.sh`가 끝난 뒤에 한다. 먼저 지우면 백업할 곳이 없어 종료가 멈춘다.
```bash
python3 scripts/backup/s3_daily.py copy
python3 scripts/backup/s3_daily.py delete   # 버킷 이름을 물어본다
```
- `copy`가 알려 주는 마지막 백업과 Redmine 백업이 **오늘 것**인지 본다. 아니면 지우지 않고 원인을 본다.
- 사본이 S3와 하나라도 다르면 `delete`가 지우지 않는다. `copy`를 다시 돌린다.
- 지우면 S3에서는 되돌릴 수 없다.

**8. 암호화한 사본** — 원본 로그와 계정 정보가 들어 있다. 암호화하지 않은 채로 올리지 않는다.
```bash
export GPG_TTY=$(tty)
F=~/zerolog-s3-keep-$(date +%Y%m%d).tar.gz.gpg
tar czf - -C ~ zerolog-s3-keep | gpg --symmetric --cipher-algo AES256 -o "$F"
gpg -d "$F" | tar tz | tail -n 5   # 파일 이름이 나오면 된다
```
- `.gpg` 파일만 비공개 구글 클라우드 저장소에 올린다. 관제 백업과 Redmine 백업이 모두 들어 있다.
- 암호를 잃으면 되살릴 수 없다. 암호는 파일과 다른 곳에 둔다.
- `~/zerolog-s3-keep`은 다음 운영일의 복원이 끝날 때까지 지우지 않는다.

## 아침 기동

| 순서 | 누가 | 할 일 | 넘어가도 되는 때 |
|---|---|---|---|
| 1 | 인프라 운영자 | 상태 버킷을 만들고 상태 파일을 올린다 | 상태 파일이 어제 받은 것과 같다 |
| 2 | G-10 담당 | 백업 버킷을 만들고 사본을 올린다 | `[OK] …개를 올리고 대조했다` |
| 3 | 인프라 운영자 | `terraform apply` → `up.sh` | `=== 완료`가 나온다 |
| 4 | G-10 담당 | 복원하고 건수를 맞춘다 | `[OK] 복원 완료` |
| 5 | G-10 담당 | 어제의 알림이 이어지는지 본다 | `[OK] 미종결 2건…` |
| 6 | G-10 담당 | 팀에 화면 주소를 알리고 G-04 담당에게 수집기를 켜도 된다고 알린다 | |

**`up.sh`는 2가 끝난 뒤에 돌린다.** 먼저 돌리면 Redmine을 되살릴 백업이 없다.
**수집기는 4가 끝난 뒤에 켠다.** 먼저 켜면 오늘 이벤트가 섞여 복원이 멈추거나 건수가 어긋난다.
**4가 끝나기 전에는 화면을 쓰지 않는다.** `up.sh`가 화면을 먼저 열기 때문에 그 사이의 화면은 비어 있다.

**2. 백업 버킷을 만들고 사본 올리기** — 첫 줄에 상태 버킷 이름을 넣는다. 계정 번호가 들어 있어 여기에 적지 않는다.
```bash
export STATE_BUCKET=<상태 버킷 이름>
terraform -chdir=terraform/backup-s3 init -reconfigure -backend-config="bucket=$STATE_BUCKET"
terraform -chdir=terraform/backup-s3 plan    # 만들 것만 있고 지울 것이 0이어야 한다
terraform -chdir=terraform/backup-s3 apply
python3 scripts/backup/s3_daily.py up
```
`BucketAlreadyExists`나 `OperationAborted`가 나오면 지운 이름이 아직 풀리지 않은 것이다. 몇 분 뒤 `apply`를 다시 한다.

**3. 기동**
```bash
terraform -chdir="$INFRA_03/terraform/daily" apply
bash "$INFRA_03/k8s/scripts/up.sh"
```

**4. 복원**
```bash
ALERT_WRITER_REPLICAS=0 bash scripts/restore/04_restore_from_zero.sh
```
`ALERT_WRITER_REPLICAS=0`은 알림 저장 코드가 든 이미지가 배포되면 뺀다.

**5. 이어지는지 확인** — 시험 알림 4건은 `prepare`로 한 번 넣어 두면 백업에 계속 남는다.
```bash
bash scripts/verify/verify_open_alerts_continuity.sh check
```

**6. 화면 주소**
```bash
kubectl get ingress console -n zerolog-app -o 'jsonpath=https://{.status.loadBalancer.ingress[0].hostname}{"\n"}'
```

## 멈췄을 때

| 나온 말 | 뜻 | 할 일 |
|---|---|---|
| `로그가 계속 들어오거나 지연이 남아 있다` | 수집기가 아직 보내고 있다 | 저녁 1을 다시 하고 백업을 다시 돌린다 |
| `NiFi 큐에 N묶음이 남아 있다` | 적재하지 못한 로그가 있다 | 원인을 본다. 버려도 되는 것이면 저녁 3의 맨 앞에 `ALLOW_NIFI_QUEUE=1`을 붙인다. 남은 것은 사라진다 |
| `버킷에 닿지 않는다` | 권한이 없거나 버킷이 없다 | `aws sts get-caller-identity`로 계정을 본다. 버킷이 없으면 아침 2를 한다 |
| `S3에 snapshots/latest.json이 없다` | 백업하지 못한 채 받으려 했다 | 지우지 않는다. 저녁 3의 출력을 본다 |
| `버킷이 비어 있지 않다` | 아침에 이미 올렸거나 새 백업이 생겼다 | 올리지 않아도 되는지 `aws s3 ls`로 본다 |
| `S3에 없는 파일이 사본 폴더에 있다` | 다른 날의 사본이 섞였다 | 그 파일을 다른 폴더로 옮기고 `copy`를 다시 돌린다 |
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
큰 변경 뒤에, 실제 백업이 복원되는지 PC의 Docker로 본다. 복원 스크립트를 그대로 돌리고 AWS에서는 백업을 읽기만 한다. S3가 떠 있는 운영 시간에만 할 수 있다.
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
| `up.sh` · `down.sh`의 옵션이나 순서 | 이 문서의 저녁 3 · 아침 3 |
| DB 테이블에 칸이 늘었다 | 없다. 덤프가 칸 이름으로 들어간다. 칸을 지우거나 이름을 바꾼 날은 복원이 멈추므로 맞춘 뒤 다시 돌린다 |

바꾼 뒤에는 AWS에 쓰기 전에 가짜 환경 시험을 돌린다. 결과는 [시험과 확인 기록](TEST-REPORT.md)에 적는다.
```bash
DOWN_SH="$INFRA_03/k8s/scripts/down.sh" bash scripts/backup/test_ops_backup_failure_keeps_environment.sh
bash scripts/restore/test_ops_restore_gate.sh
python3 scripts/backup/test_s3_daily.py
INFRA_03="$INFRA_03" bash scripts/verify/test_ops_open_alerts_continue_after_restore.sh   # PostgreSQL 실행 파일이 있어야 한다
```

## 정하지 못한 것
- **종료를 시작하는 시각** — 인프라 운영자가 정한다. S3까지 17:30 안에 지우려면 17:20보다 앞당겨야 한다.
- **운영 시간 중의 주기 백업** — 간격과 방법을 G-10 담당이 정한다. 정할 때까지 종료 때 한 번만 백업한다. 지금 백업은 수집기가 멈춰 있어야 성공한다.
- **백업 버킷에 닿는 역할** — G-10 담당과 인프라 운영자가 정한다. 정할 때까지 같은 계정이면 버킷 정책이 막지 않는다.
- **복원 전에 화면이 열리는 것** — G-10 담당이 정한다. 정할 때까지 복원이 끝나기 전에는 화면을 쓰지 않는다.
