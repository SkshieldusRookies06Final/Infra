# 02-3 알림 메시지
> 트리: 부품 · 상위: 02_DevSpec.md — 이 문서는 기본 설계서(`02_DevSpec.md`) 아래의 공통 인터페이스 명세(부품)다. 여러 스토리가 같이 쓰는 정의를 둔다.
> 참조: 이 문서가 따르는 정의 1개. 줄 앞의 대괄호 두 겹은 그 정의의 이름표이고, 본문에서도 같은 이름표로 가리킨다(검사 도구가 읽는다).
> - [[TERM]] 용어(기본 설계서 [용어](02_DevSpec.md#용어-term)) — 이 문서가 쓰는 것: 탐지 결과 · 탐지 작업 · 알림 처리 작업 · 알림 · 그룹 키 · 위험 등급 · 정탐 확률 · 담당 요원 · AI 탐지 ↔ ML 정탐 확률(2차 탐지는 하지 않는다) · 선별(쓰지 않는 낱말 — [선별 결과 — 삭제](#선별-결과--삭제))

**한눈에**

- 하는 일: 알림 토픽(`alerts.new`)의 메시지 하나(탐지 결과)의 필드 10개(필수 9개)와 위험 등급 값 셋, PostgreSQL 알림 테이블의 열과 알림 응답 모양을 정한다.
- 정탐 확률(`ml_probability`)과 담당 요원(`assignee_id`)은 메시지의 필드가 아니라 PostgreSQL 알림 행의 열이다.
- 문서 상태: 확정이다. 미정은 "미정 — 정하는 사람"으로 적었다.
- 검수할 때 볼 것:
  - 필드 표의 이름 · 타입 · 필수 · 허용 값이 탐지 작업과 알림 처리 작업이 쓰는 것과 같은가.
  - 미정 셋(`detection_id`의 바이트 형식 · 건수 규칙의 `occurred_at` · 근거 검색 구간의 폭)의 정하는 사람이 맞는가.
  - [테스트](#테스트)의 짝 없는 이름 둘을 닫을 스토리가 정해졌는가.

## 필드 {#ALERT-Fields}
제목 끝의 `{#ALERT-Fields}` — 이 절의 이름표다. 다른 문서의 `[[ALERT-Fields]]`이 이 절을 가리킨다.

알림 토픽(`alerts.new`)의 메시지 하나는 아래 필드를 가진 JSON 객체다.

- 탐지 작업이 규칙에 걸린 이벤트 한 건마다 하나를 만든다(탐지 결과). 한 이벤트가 규칙 여럿에 걸려도 하나이고, 걸린 규칙은 모두 `matched_rules`에 싣는다([걸린 규칙 목록](#걸린-규칙-목록)).
- 건수를 세는 규칙은 기준을 넘을 때 하나를 만든다(`G-25_Threshold.md`).
- 알림 처리 작업이 받아 PostgreSQL에 알림 한 건으로 저장한다. 탐지 결과 한 건이 알림 한 건이다.
- 같은 규칙 · 같은 그룹 키 값의 반복을 알림 한 건으로 묶는 것은 고도화다(`G-20_OpenAlert.md`).
- 알림 서비스는 저장된 알림을 PostgreSQL에서 읽어 화면에 보낸다.
- ML 서비스도 이 메시지를 따로 읽어 정탐 확률을 계산하고, 알림 처리 작업이 저장한 알림 행의 열에 쓴다(`G-36_MLProbability.md`).
- 메시지에는 확률을 싣지 않는다.

| 필드 | 타입 | 필수 | 허용 값·형식 | 뜻 |
|---|---|---|---|---|
| detection_id | string | 예 | SHA-256 16진수 64자 | 탐지 결과 식별자. 탐지 결과 하나를 가리키는 값이고 탐지 작업이 계산한다. 같은 값은 같은 탐지 결과다 |
| rule_id | string | 예 | | 규칙 번호. 걸린 규칙이 여럿이면 대표 규칙(`matched_rules`의 맨 앞)의 번호다 |
| engine | string | 예 | simple · threshold | 엔진 종류 |
| source_type | string | 예 | 이벤트 스키마의 로그 소스 값 | 이 탐지 결과의 근거 이벤트의 로그 소스 |
| priority | string | 예 | 위험 등급([[ALERT-Priority]] — [위험 등급](#위험-등급-alert-priority)) | 위험 등급. 탐지 규칙 테이블에 적은 값 그대로 |
| group | object | 예 | | 그룹 키의 이름과 값 |
| matched_rules | array | 예 | 항목마다 `rule_id` · `priority` · `group` | 걸린 규칙 목록([걸린 규칙 목록](#걸린-규칙-목록)) |
| occurred_at | string | 예 | ISO 8601 UTC | 발생 시각. 한 건 규칙은 근거 이벤트의 `@timestamp`다. 건수를 세는 규칙(R-101 · R-102)은 시간 창의 시작이다(G-25) |
| detected_at | string | 예 | ISO 8601 UTC | 엔진이 탐지한 시각. 탐지 지연을 재는 기준 |
| response | string | 아니오 | | 권장 대응의 이름 |

- 필드는 10개이고 필수가 9개다.
- 규칙 이름은 메시지에 싣지 않는다. 화면에 보내는 알림 응답에서 알림 서비스가 붙인다([알림 응답 모양](#알림-응답-모양) · ADR-152).
- `engine`의 값은 simple · threshold 둘뿐이다.
- 메시지 키는 "대표 규칙의 번호 + 그 그룹 키 값"이다(`02-2_Topics.md`).
- `occurred_at` · `detection_id`의 이름을 바꾸려면 G-07 담당이 바꾸고 설계 문서를 같이 고친다.

### 걸린 규칙 목록
한 이벤트가 단건 규칙 여럿에 걸려도 탐지 결과는 하나다(요구사항 정의서 v1.3 RQ-11 · RQ-13 · ADR-130). 같은 로그에 알림이 여러 개 울리지 않게 한다.

- 탐지 작업은 처음 맞은 규칙에서 멈추지 않고 모든 규칙에 대어 본다. 걸린 규칙은 모두 `matched_rules`에 담는다.
- 항목마다 `rule_id` · `priority` · `group`(그 규칙의 그룹 키 이름과 값)이다.
- 위험 등급 높은 순(P1 → P2 → P3)으로 놓고, 같으면 규칙 번호 순이다.
- 맨 앞 항목이 대표 규칙이다. 메시지의 `rule_id` · `priority` · `group`은 대표 규칙의 것이다. 알림의 대상은 대표 규칙의 그룹 키 값이다(RQ-13).
- 배열에는 단건 규칙만 담는다. 건수를 세는 규칙(R-101 · R-102)의 탐지 결과는 따로 나오고 배열에 항목 하나다.
- 배열의 이름과 항목 모양은 초안이다. G-06 담당이 확정하고 G-07 · G-21 담당에게 알린다(ADR-127).

### `detection_id`
계산에 넣는 값(요구사항 정의서 v1.3 RQ-11 · RQ-14):

| 규칙 | 넣는 값 |
|---|---|
| 한 건 규칙 | 정렬한 걸린 규칙 번호 목록(`matched_rules`의 `rule_id`들)과 근거 이벤트의 `event_id` |
| 임계치 규칙(R-101 · R-102) | `rule_id` · 그룹 키 값 · 시간 창의 시작 |

- 넣는 값을 아래 순서로 이어 UTF-8로 바꾸고, SHA-256을 소문자 16진수 64자로 적는다.
  - 한 건 규칙: `event_id` + `|` + 걸린 `rule_id`들(번호 오름차순, `,`로 연결) — G-06 [결정과 이유](../adr/G-06_DetectEngine.md).
  - 임계치 규칙: `rule_id` + `|` + 그룹 키 값 + `|` + 시간 창의 시작(ISO 8601 UTC 밀리초) — G-25 [건수 세기 엔진](G-25_Threshold.md#건수-세기-엔진-g-25a).
  - 임계치 규칙은 그룹 키 값이 빈 이벤트를 세지 않아 빈 값이 입력에 오지 않는다.
- 알림 처리 작업은 알림 행에 이 값을 같이 저장하고 같은 값은 한 번만 저장한다(알림 테이블의 고유 제약).
- 그래서 탐지 작업이 배치를 다시 돌려 같은 탐지 결과를 두 번 써도 알림은 하나다.
- ML 서비스가 정탐 확률을 쓸 알림 행을 이 값으로 찾는다.
- 이어 붙인 값이 아니라 해시로 둔다. 규칙 번호와 `event_id`를 이어 붙이면 근거 이벤트의 식별자가 알림에 실리기 때문이다([이 메시지에 두지 않는 것](#이-메시지에-두지-않는-것)).

### `source_type`
- 알림이 어느 로그 소스에서 온 것인지를 알림만 보고 알 수 있게 한다.
- 로그 소스 둘을 보는 규칙이 없다. 필드는 그대로 둔다.
- 알림 그룹핑(고도화)을 넣을 때 처음 로그 소스를 지키는 것은 `G-20_OpenAlert.md`가 정한다.

### 이 메시지에 두지 않는 것
| 두지 않는 것 | 대신 |
|---|---|
| `alert_key` · `event_count` · `first_event_at` · `last_event_at` | 알림 그룹핑(고도화)과 함께 `G-20_OpenAlert.md`가 다룬다 |
| `kind`(new · update) | 필수 범위의 알림 처리 작업은 탐지 결과마다 새 알림을 만든다(`G-07_AlertFeed.md`) |
| `risk_score`(위험 점수) · `triage`(선별 결과) · `score_reasons`(점수 근거) | 위험 점수와 선별을 쓰지 않고 위험 등급만 쓴다(팀 결정) |
| `event_ids`(근거 이벤트 식별자 목록) | 근거는 검색해서 본다 |
| 탐지 방식 값(규칙 · ML) · 모델 점수 · 모델 버전 | 알림은 모두 규칙이 만든다 |
| 정탐 확률 · 담당 요원 | PostgreSQL 알림 행의 열이다 |

**`kind`.**

- 탐지와 알림은 Spark 작업 둘이고 Redis는 정규화 캐시로만 쓴다(데이터 흐름도 v3). 그래서 탐지 작업은 미종결 알림이 있는지 모른다.
- 알림 그룹핑(고도화)을 넣으면 새 알림인지 갱신인지는 알림 처리 작업이 PostgreSQL을 보고 정한다(`G-20_OpenAlert.md`).

**`event_ids`.**

- 알림은 근거 이벤트를 하나하나 가리키지 않는다.
- 근거는 `group`의 값 · 발생 시각 앞뒤 구간 · `source_type`으로 이벤트를 검색해서 본다.
- 구간의 폭은 미정 — G-19 담당이 정한다.
- 검색을 여는 조건의 세부는 `G-19_AlertReview.md`가 정한다.

**탐지 방식 · 모델 필드.**

- 2차 탐지(규칙이 놓친 것을 ML이 찾는 것)는 하지 않는다.

**정탐 확률(`ml_probability`).**

- ML 서비스가 이 메시지를 읽어 계산한 뒤 알림 행의 열에 쓴다(`G-36_MLProbability.md`).
- ML 서비스는 이 메시지(`alerts.new`)만 읽는다. 확률을 붙일 알림은 `detection_id`로 찾는다(`../adr/00_공통_결정기록.md` ADR-118).
- 그 열과 알림 응답의 필드 이름은 `ml_probability`다. 0 이상 1 이하의 실수이며 계산 전에는 비어 있다(null).

**담당 요원(`assignee_id`).**

- 알림을 확인한 요원의 사용자 식별자다. NEW에서는 비어 있다.
- 알림 행의 열이자 알림 응답의 필드다(`G-07_AlertFeed.md` · `G-19_AlertReview.md`).

## 위험 등급 {#ALERT-Priority}
제목 끝의 `{#ALERT-Priority}` — 이 절의 이름표다. 다른 문서의 `[[ALERT-Priority]]`이 이 절을 가리킨다.

`priority`: P1, P2, P3.

| 값 | 뜻 | 요원이 할 일 |
|---|---|---|
| P1 | 지금 침해가 진행 중이거나 방어 수단이 꺼졌다 | 바로 확인하고 대응한다 |
| P2 | 공격 시도가 탐지됐다 | 근무 중에 확인한다 |
| P3 | 참고할 이상 징후 | 모아서 본다 |

**등급을 정하는 법.**

- 등급은 규칙마다 정한다. 탐지 규칙 테이블에 적은 값이 그 규칙이 만든 알림의 등급이다.
- 로그 소스로 정하지 않고, 점수로 다시 계산하지 않는다.
- ML 정탐 확률은 위험 등급을 바꾸지 않는다.

**규칙마다의 등급.**

- 조건까지 정한 CloudTrail 규칙은 P1(R-002 · R-003 · R-004 · R-006)과 P2(R-007 · R-102)를 쓴다.
- 건수를 세는 규칙 가운데 R-101(web) · R-103(aws_waf)의 등급은 담당이 정한다(ADR-132).
- AWS WAF 규칙(R-001 · R-005)의 등급은 2026-12-11까지 정한다.
- P3에 해당하는 규칙은 진행하면서 정한다(시스템 아키텍처 정의서 · 요구사항 정의서 RQ-13).
- P3 규칙을 더하려면 탐지 규칙 테이블에 행을 더하기만 하면 된다. 이 명세는 고치지 않는다.
- P3를 쓰려던 2차 탐지(규칙이 놓친 것을 ML이 찾는 것)는 하지 않는다.

**목록의 순서.**

- 관제 메인의 목록은 위험 등급이 높은 것부터 보인다. 같은 등급 안에서는 발생 시각이 늦은 것부터 보인다(G-07 담당 확인 — `G-07_AlertFeed.md`).

## 알림 테이블 {#ALERT-Table}
제목 끝의 `{#ALERT-Table}` — 이 절의 이름표다. 다른 문서의 `[[ALERT-Table]]`이 이 절을 가리킨다.

알림 처리 작업이 위 메시지를 PostgreSQL의 알림 테이블에 저장한다. 세 쪽이 이 테이블에서 만난다(기본 설계서 [알림 테이블에서 만난다](02_DevSpec.md#알림-테이블에서-만난다)).

| 누가 | 쓰는 열 | 고치지 않는 것 |
|---|---|---|
| 알림 처리 작업(Spark) | 메시지에서 온 열 · 상태 NEW · 상태 변경 이력 첫 줄 | 만든 행을 다시 고치지 않는다 |
| 알림 서비스(Spring) | `status` · `verdict` · `assignee_id` · `updated_at` · 상태 변경 이력 | 메시지에서 온 열 · `ml_probability` |
| ML 서비스(Python) | `ml_probability` 하나 | 그 밖의 모든 열 |

- 세 쪽이 자기 열만 고치는 것은 서비스마다의 DB 계정과 열 단위 권한이 막는다(`G-01_Skeleton.md` [서비스마다의 DB 계정](G-01_Skeleton.md#서비스마다의-db-계정)).
- 테이블은 `data/postgres-init/04_alerts.sql` 하나로 만든다. SQL 원문은 `G-07_AlertFeed.md` [스키마 파일](G-07_AlertFeed.md#스키마-파일)에 있다.
- 알림 그룹핑(고도화)의 열과 제약은 `G-20_OpenAlert.md`가 더한다.

### 알림 (`alerts`)
- 열 이름은 알림 메시지의 필드 이름 · 응답 필드 이름과 같다.
- `group`만 열 이름이 `group_key`다. GROUP은 SQL 예약어다.

| 열 | 타입 · 제약 | 쓰는 쪽 |
|---|---|---|
| `id` | `BIGSERIAL` 기본 키. 알림 번호 | DB가 매긴다 |
| `detection_id` | `CHAR(64) NOT NULL` · 고유 제약 `uq_alerts_detection_id` | 알림 처리 작업 |
| `rule_id` | `TEXT NOT NULL` | 알림 처리 작업 |
| `engine` | `TEXT NOT NULL` · simple · threshold만 | 알림 처리 작업 |
| `source_type` | `TEXT NOT NULL` · cloudtrail · aws_waf · web만 | 알림 처리 작업 |
| `priority` | `TEXT NOT NULL` · P1 · P2 · P3만 | 알림 처리 작업 |
| `group_key` | `JSONB NOT NULL`. 메시지의 `group` 객체 그대로 | 알림 처리 작업 |
| `matched_rules` | `JSONB NOT NULL`. 메시지의 배열 그대로 | 알림 처리 작업 |
| `occurred_at` · `detected_at` | `TIMESTAMPTZ NOT NULL` | 알림 처리 작업 |
| `response` | `TEXT`. 비어도 된다 | 알림 처리 작업 |
| `created_at` | `TIMESTAMPTZ NOT NULL DEFAULT now()`. 저장한 시각 | DB가 적는다 |
| `status` | `TEXT NOT NULL DEFAULT 'NEW'` · NEW · ACK · CLOSED만 | 알림 처리 작업은 NEW로만 쓴다. 바꾸는 것은 알림 서비스 |
| `verdict` | `TEXT` · 아래 판정 값 셋만. 종결 전에는 비어 있다 | 알림 서비스 |
| `assignee_id` | `TEXT`. 담당 요원의 아이디(게이트웨이가 붙이는 `X-User-Id` — `G-02_Login.md`). NEW에서는 비어 있다 | 알림 서비스 |
| `updated_at` | `TIMESTAMPTZ NOT NULL DEFAULT now()`. 상태를 바꾼 시각 | 알림 서비스 |
| `ml_probability` | `DOUBLE PRECISION` · 0 이상 1 이하. 비어 있을 수 있다 | ML 서비스 |

판정 값:

| 값 | 판정 |
|---|---|
| `TRUE_POSITIVE` | 정탐 |
| `FALSE_POSITIVE` | 오탐 |
| `BENIGN` | 정상 행위 |

상태와 열이 맞는지는 DB가 본다(테이블의 CHECK 제약):

| `status` | `assignee_id` | `verdict` |
|---|---|---|
| NEW | 비어 있다 | 비어 있다 |
| ACK | 있다 | 비어 있다 |
| CLOSED | 있다 | 있다 |

- `assignee_id`는 사용자 테이블을 외래 키로 가리키지 않는다. 사용자 테이블은 인증 서비스가 맡는다.
- 색인은 둘이다 — 목록용 `(status, priority, occurred_at DESC)` · 요약용 `(created_at)`.
- 열을 더하거나 바꾸면 알림 처리 작업 · 알림 서비스 · ML 서비스의 담당에게 알린다(ADR-127).

### 상태 변경 이력 (`alert_history`)
| 열 | 타입 · 제약 | 뜻 |
|---|---|---|
| `id` | `BIGSERIAL` 기본 키 | 줄 번호 |
| `alert_id` | `BIGINT NOT NULL` · `alerts(id)`를 가리키는 외래 키 | 알림 번호 |
| `from_status` | `TEXT` · NEW · ACK · CLOSED만. T1에서는 비어 있다 | 이전 상태 |
| `to_status` | `TEXT NOT NULL` · NEW · ACK · CLOSED만 | 다음 상태 |
| `memo` | `TEXT` | 메모. 종결(T3)의 메모가 여기 있다 |
| `changed_by` | `TEXT NOT NULL` | 바꾼 사람. 요원의 아이디 또는 `SYSTEM` |
| `changed_at` | `TIMESTAMPTZ NOT NULL DEFAULT now()` | 바꾼 시각 |

- 알림 처리 작업이 쓴 줄(T1)의 `changed_by`는 `SYSTEM`이다. 아이디는 영문 소문자만 쓰므로(`G-02_Login.md`) 요원의 아이디와 겹치지 않는다.
- 줄은 고치거나 지우지 않는다.
- 색인은 상세 화면이 이력을 찾을 때 쓰는 `(alert_id)` 하나다.
- 요원별 종결 수(`G-27_ReportStats.md`)는 `to_status`가 CLOSED인 줄을 `changed_by`로 센다. 알림 테이블에는 종결한 사람 열을 두지 않는다.

### 알림 응답 모양
알림 서비스의 목록 · 스트림(`G-07_AlertFeed.md`) · 상세(`G-19_AlertReview.md`)는 알림 하나를 이 모양으로 싣는다. 상세는 필드를 더할 수 있다(ADR-127).

```json
{
  "id": 123,
  "detection_id": "<소문자 16진수 64자>",
  "rule_id": "R-002",
  "rule_name": "루트 계정 사용",
  "engine": "simple",
  "source_type": "cloudtrail",
  "priority": "P1",
  "group": { "cloud_account": "123456789012" },
  "matched_rules": [ { "rule_id": "R-002", "priority": "P1", "group": { "cloud_account": "123456789012" } } ],
  "occurred_at": "2026-12-14T01:00:00Z",
  "detected_at": "2026-12-14T01:00:02Z",
  "response": null,
  "status": "NEW",
  "verdict": null,
  "assignee_id": null,
  "ml_probability": null,
  "created_at": "2026-12-14T01:00:03Z",
  "updated_at": "2026-12-14T01:00:03Z"
}
```

- 비어 있는 값은 필드를 빼지 않고 `null`로 싣는다.
- `rule_name`은 알림 행에 없다. 알림 서비스가 `rule_id`로 탐지 규칙 테이블(`detect_rules`)의 `name`을 읽어 싣는다(ADR-152).
- 그 번호의 규칙 행이 없으면 `rule_name`에 `rule_id`와 같은 값을 싣는다.
- 이름은 응답할 때의 규칙 이름이다. 규칙 이름을 바꾸면 지난 알림에도 새 이름이 보인다.
- 시각은 UTC이고 끝이 `Z`다.
- `group`은 테이블의 `group_key`다.

## 선별 결과 — 삭제
선별 결과(`triage`)는 쓰지 않는다. 즉시 대응 · 확인 필요 · 기록만으로 나누지 않는다.
참조 이름 `ALERT-Triage`는 없다.

## 테스트
아래 두 이름은 스토리 파일(`../stories/`)의 인수조건 행으로 닫는다(ADR-123).

- 같은 이름의 행은 스토리 파일에 없고 인수조건 집계(245행)에도 들어가지 않는다.
- 짝은 이름 목록 아래 표에 있다.
- 짝이 없는 이름은 계획 회의에서 닫을 스토리를 정한다.

test_alert_required_fields_have_values
test_alert_enum_values_only

| 이 문서의 이름 | 닫는 스토리 행 |
|---|---|
| test_alert_required_fields_have_values | 짝 없음 — `test_alert_new_message_creates_row`(G-07)는 상태와 위험 등급만 본다 |
| test_alert_enum_values_only | 짝 없음 |

알림 그룹핑을 보는 네 이름과 그 짝은 `G-20_OpenAlert.md` [테스트](G-20_OpenAlert.md#테스트) 아래에 있다.

- `test_alert_key_same_for_same_rule_and_group`
- `test_alert_merge_keeps_alert_key`
- `test_alert_merge_keeps_source_type`
- `test_alert_merge_keeps_first_event_at`
