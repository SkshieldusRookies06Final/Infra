# G-10 시험과 확인 기록

**한눈에**

- 태스크마다 시험이 하나씩 있다. 시험 통과와 AWS 확인은 따로 적는다. 둘 다 되어야 끝난 것이다.
- 매일의 순서와 명령은 [하루 운영 절차](RUNBOOK.md)에 있다.
- 자동 검사(CI)는 이 시험을 돌리지 않는다. 스크립트를 고친 사람이 직접 돌리고 이 문서를 고친다.

## 지금 상태

| 태스크 | 시험(2026-12-30 · `bd8a2fe`) | AWS 확인 |
|---|---|---|
| G10-T-001 백업 | 27개 통과 | 백업 예행 2회 성공. 정식 종료 백업은 아직(12-30은 하지 못했다) |
| G10-T-001 S3 내리기 · 올리기(`s3_daily.py`) | 13개 통과 | 12-30 밤에 같은 방식의 도구로 받아 대조하고 버킷을 지웠다. 다시 만들어 올리는 것은 01-04 |
| G10-T-002 복원 | 25개 통과 | 아직. 실제 백업을 PC에 복원하는 예행은 통과(12-30) |
| G10-T-003 알림 이어짐 | 13개 통과 | 시험 알림 4건이 백업에 들어 있다. 복원 뒤 확인은 01-04 |

## 시험 돌리기
저장소 맨 위 폴더에서 돌린다. 가짜 `aws` · `kubectl`을 쓰므로 AWS에 닿지 않는다.

```bash
export INFRA_03=<infra_03 폴더>
DOWN_SH="$INFRA_03/k8s/scripts/down.sh" bash scripts/backup/test_ops_backup_failure_keeps_environment.sh
bash scripts/restore/test_ops_restore_gate.sh
python3 scripts/backup/test_s3_daily.py
bash scripts/verify/test_ops_open_alerts_continue_after_restore.sh
```

- `FAIL`이 하나도 없고 종료 코드(`echo $?`)가 0이면 통과다.
- 셋째 시험은 PostgreSQL 실행 파일(`initdb`)이 있어야 한다. 없으면 `[중단]`이 나오고, 이것은 통과가 아니다.

| 인수조건 | 시험이 보는 것 |
|---|---|
| `test_ops_backup_failure_keeps_environment` | 10가지 실패에서 멈춘다 · `latest.json`이 그대로다 · `down.sh`가 지우지 않는다 |
| `test_ops_restore_counts_match_backup` | 복원한 알림 상태와 이벤트 수가 백업과 같다 |
| `test_ops_restore_mismatch_blocks_open` | 건수가 다르면 1로 끝나고 화면을 내리며 두 작업이 0개다 |
| `test_ops_open_alerts_continue_after_restore` | NEW 1 · ACK 1 · CLOSED 2가 그대로이고 새 알림 1건이 NEW다 |

## 일부러 깨뜨려 본 것

| 깨뜨린 것 | 시험 결과 |
|---|---|
| 백업이 실패해도 성공으로 끝낸다 | 실패로 잡는다 |
| 복원 건수를 대조하지 않는다 | 실패로 잡는다 |
| 건수가 달라도 화면을 내리지 않는다 | 실패로 잡는다 |
| 알림이 저장되지 않는다 · 어제 알림의 상태나 이력이 바뀐다 | 실패로 잡는다 |
| 업로드 명령의 실패를 무시한다 | 통과한다. 다음 줄의 크기 확인이 멈춘다 |
| `fix_sequences.sql`을 뺀다 | 통과한다. 덤프가 번호를 되돌려 차이가 나지 않는다 |

## 백업이 생기는 곳
백업 스크립트는 S3에만 쓴다. 운영 시간이 끝나면 `s3_daily.py`로 PC의 `~/zerolog-s3-keep`에 받고 S3에서는 지운다(ADR-183). 아래는 운영 시간의 모습이다.

```
s3://zerolog-backup-ap-northeast-2/snapshots/
├─ latest.json               마지막으로 성공한 백업
└─ <UTC 시각>/
   ├─ zerolog.dump           알림 · 규칙 · 사용자
   ├─ events.ndjson.gz       이벤트
   └─ backup_manifest.json   건수 · 해시
```

```bash
aws s3 ls s3://zerolog-backup-ap-northeast-2/snapshots/ --recursive | tail -n 5
aws s3 cp s3://zerolog-backup-ap-northeast-2/snapshots/latest.json - | grep -E 'backup_id|es_doc_count|pg_alert_count'
```

## AWS 확인 기록
백업이나 복원을 한 날마다 한 줄을 더한다. 계정 번호와 로그 내용은 적지 않는다.

| 한국 시각 | 한 일 | 백업 이름 | 이벤트 | 알림 | 결과 |
|---|---|---|---|---|---|
| 12-30 11:17 | 백업 예행 | `20261230T021715Z` | 5,291 | 0 | 성공 |
| 12-30 14:20 | 백업 예행 | `20261230T052039Z` | 38,203 | 4 | 성공 |
| 12-30 16:57 | 종료 전에 PC로 받은 사본을 백업 형식으로 바꿔 올림 | `20261230T075717Z` | 51,811 | 4 | 성공. 다시 받아 대조했다. 복원은 아직 |
| 12-30 17:20 | 정식 백업 · 종료 | 없음 | | | S3에 정식 백업이 없는 채 삭제가 시작됐다. 종료에 쓴 명령을 확인한다 |
| 12-30 저녁 | 복원 예행(PC의 PostgreSQL 17 · Elasticsearch 7.10) | `20261230T075717Z` | 51,811 | 4 | 성공(21초). 건수와 알림 4건의 상태가 같다. EKS에서는 아직 |
| 12-30 밤 | 버킷의 파일 19개(26.3MB)를 PC로 받아 대조하고 버킷 삭제 | 3개 모두 | | | 성공. 이전 판까지 21개를 지웠다 |
| 01-04 아침 | 버킷을 다시 만들고 사본 올리기 | | | | |
| 01-04 아침 | 복원 · 건수 대조 | `20261230T075717Z` | | | |
| 01-04 아침 | `verify_open_alerts_continuity.sh check` | `20261230T075717Z` | | | |
| 01-04 저녁 | 정식 백업 · 종료 | | | | |

12-31 ~ 01-03은 운영하지 않는다. 01-04 아침에는 `latest.json`(12-30 14:20)이 아니라 위의 사본으로 복원한다. 먼저 [하루 운영 절차](RUNBOOK.md#아침-기동)의 아침 2로 버킷을 되살린다.
```bash
MANIFEST_KEY=snapshots/20261230T075717Z/backup_manifest.json ALERT_WRITER_REPLICAS=0 bash scripts/restore/04_restore_from_zero.sh
bash scripts/verify/verify_open_alerts_continuity.sh check
```

## 끝났다고 말할 수 있는 때
- [ ] 정식 종료 백업이 성공하고 환경이 지워졌다(T-001)
- [ ] 저녁에 S3를 내리고 다음 운영일 아침에 사본을 올렸다(T-001)
- [ ] 다음 운영일에 복원한 건수가 백업과 같다(T-002)
- [ ] 복원 뒤 시험 알림 4건이 그대로다(T-003)
- [ ] 알림 저장 이미지가 배포된 뒤 새 이벤트 1건이 NEW 알림이 된다(T-003)
- [ ] 스토리 PR이 리뷰와 자동 검사를 통과해 `develop`에 들어갔다

## 정하지 못한 것
- **CI에서 시험 돌리기** — 팀장과 정한다. 정할 때까지 고친 사람이 직접 돌린다.
- **건수가 다를 때 막는 것을 AWS에서 볼지** — G-10 담당이 정한다. 정할 때까지 가짜 환경의 시험으로 본다.
