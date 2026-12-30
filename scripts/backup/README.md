# G-10 백업과 복원

기동과 종료는 `infra_03/k8s/scripts/`의 `up.sh` · `down.sh`(G-03)가 한다. 이 스토리는 그 사이에 끼우는 백업과 복원만 맡는다.

매일의 순서와 명령, 멈췄을 때 할 일은 [하루 운영 절차](../../docs/tasks/G10-Task/RUNBOOK.md)에 있다.

| 때 | 하는 일 |
|---|---|
| 17:20 | ① 관제 대상 EC2의 수집 에이전트 · Fluent Bit을 멈춘다 ② `BACKUP_SCRIPT=<저장소>/scripts/backup/02_backup_before_teardown.sh infra_03/k8s/scripts/down.sh` ③ `s3_daily.py copy` → `s3_daily.py delete`(백업 버킷은 운영 시간에만 둔다 — ADR-183) |
| 09:30 | ① `terraform/backup-s3`를 적용하고 `s3_daily.py up` ② `terraform apply` ③ `up.sh`(탐지 · 알림 저장 0개가 기본값) ④ `bash scripts/restore/04_restore_from_zero.sh` ⑤ 수집 에이전트를 켠다 |

- 백업이 실패하면 `down.sh`가 환경을 지우지 않는다. `latest.json`도 어제 것이 남는다.
- 복원한 건수가 다르면 관제 화면 Ingress를 내리고 탐지 · 알림 저장을 시작하지 않는다.
- 첫날은 백업이 없으므로 `FIRST_RUN=1`을 붙인다.
- 알림 처리 작업의 이미지가 나오기 전에는 `ALERT_WRITER_REPLICAS=0`을 붙인다.
- Redmine은 `down.sh`가 `redmine.sh`로 따로 백업한다.
- 덤프에 행이 있는 테이블은 백업한 내용으로 바뀐다. 오늘 초기화 파일에 더한 탐지 규칙은 복원 뒤에 다시 넣어야 한다.

## 시험
가짜 `aws` · `kubectl`로 돌린다. 실제 계정에 닿지 않는다.
```bash
bash scripts/backup/test_ops_backup_failure_keeps_environment.sh   # down.sh가 다른 곳이면 DOWN_SH=<경로>
bash scripts/restore/test_ops_restore_gate.sh
python3 scripts/backup/test_s3_daily.py
bash scripts/verify/test_ops_open_alerts_continue_after_restore.sh
```
