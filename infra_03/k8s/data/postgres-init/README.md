# PostgreSQL 초기화 파일 (클라우드용, 2026-12-28)

빈 볼륨으로 처음 뜰 때 이름 순서대로 한 번 돈다. 쿠버네티스에서는 `up.sh`가 이 폴더를 ConfigMap `postgres-init`으로 만든다.

| 파일 | 가져온 곳 | 고친 것 |
|---|---|---|
| `00` · `01` · `02` · `04` · `05` · `06` | infra `feature/G-01-skeleton` `SSOT/db/postgres-init/` | 없음 |
| `03_auth_schema.sh` | backend `develop` `data/postgres-init/` (G-02) | 없음. SSOT에서 빠져 있어 auth 테이블이 안 만들어졌다 |
| `10_service_accounts.sh` | SSOT | auth 부분만 고침(아래) |

**`10_service_accounts.sh`에서 고친 것**

- `GRANT ... TO auth_service;, auth.login_unknown_attempts TO auth_service;`: 한 줄에 두 문장이 붙은 문법 오류였다. 이 줄에서 초기화가 멈췄다.
- G-22 몫인 `users.fail_count` · `locked_until`과 `login_unknown_attempts`는 아직 테이블이 없어 권한을 뺐다. G-22가 `03_auth_schema.sh`에 칸과 테이블을 더할 때 주석의 두 줄을 되살린다.
- `auth_audit`의 `id` 읽기는 G-02 명세(187행)에서 뺐으므로 주지 않는다.

**뺀 것:** `99_legacy_control_plane.sql`. v6의 control-plane용 `legacy` 스키마라 v7 서비스는 쓰지 않는다.

**아직 넣지 않은 것**

- 탐지 규칙 시드: backend `feature/G-17a-web-rules`의 `95_seed_rules.sql`과 `rules/g17a/*.sql`.
- 자산 · GeoIP 시드: backend `feature/G-04c-collect-cloudtrail`의 `96` · `97`. GeoIP CSV는 커서 ConfigMap에 들어가지 않는다. 볼륨이나 이미지로 넣어야 한다.

규칙 시드가 없으면 탐지 작업이 규칙을 못 읽어 알림이 생기지 않는다. 담당 브랜치가 머지되면 이 폴더에 더한다.

## 로컬 시험 (postgres:17-alpine, 2026-12-28)

- 초기화 8개 파일이 모두 오류 없이 끝났다.
- 계정별로 되어야 할 일 9개, 막혀야 할 일 8개, 모두 17개를 확인했고 전부 맞았다.

| 계정 | 되는 것 | 막히는 것 |
|---|---|---|
| auth_service | users 읽기, signup_attempts 쓰기, auth_audit 넣기 | auth_audit 읽기, users 삭제, alert 스키마 |
| detect_job | detect_rules 읽기 | detect_rules 쓰기 |
| nifi_enrich | 자산 · GeoIP · 차단 IP 읽기 | 알림 |
| alert_service | 알림 + 규칙 이름 조인 | 규칙 조건 칸, 알림 삭제 |
| report_service | 보고용 뷰 | 알림 테이블 직접 |
| ml_export | 알림 · 검증 데이터 읽기 | auth |
