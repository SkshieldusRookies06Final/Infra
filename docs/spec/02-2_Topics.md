# 02-2 Kafka 토픽
> 트리: 부품 · 상위: 02_DevSpec.md — 이 문서는 기본 설계서(`02_DevSpec.md`) 아래의 공통 인터페이스 명세(부품)다. 여러 스토리가 같이 쓰는 정의를 둔다.
> 참조: 이 문서가 따르는 정의 4개. 줄 앞의 대괄호 두 겹은 그 정의의 이름표이고, 본문에서도 같은 이름표로 가리킨다(검사 도구가 읽는다).
> - [[TERM]] 용어(기본 설계서 [용어](02_DevSpec.md#용어-term)) — 이 문서가 쓰는 것: 원본 로그 · raw 토픽 · 정규화 이벤트 · 탐지 결과 · 탐지 작업 · 알림 처리 작업 · 수집 에이전트 · 수집 엔드포인트 · DLQ · 재전송 · 중복 · Elasticsearch · 위험 등급 · 그룹 키
> - [[EVT-Source]] 로그 소스(이벤트 스키마 [로그 소스](02-1_EventSchema.md#로그-소스-evt-source)) — 이 문서가 쓰는 것: cloudtrail · aws_waf · web(로그 소스 값마다 raw 토픽 하나 — [raw 토픽](#raw-토픽)) · 로그 소스 값(DLQ의 메시지 키)
> - [[EVT-Id]] 이벤트 식별자와 중복(이벤트 스키마 [이벤트 식별자와 중복](02-1_EventSchema.md#이벤트-식별자와-중복-evt-id)) — 이 문서가 쓰는 것: 토픽에서는 중복을 지우지 않는다. 적재는 `event_id`로, 알림 저장은 `detection_id`로 가린다
> - [[ALERT-Fields]] 알림 필드(알림 명세 [필드](02-3_Alert.md#필드-alert-fields)) — 이 문서가 쓰는 것: `alerts.new` 메시지의 규칙 · 그룹 키 값 · 위험 등급 · `occurred_at` · `detection_id`

**한눈에**

- 하는 일: Kafka 토픽 일곱(원본 셋 · 정규화 · 알림 · DLQ 둘)의 생산 · 소비 · 메시지 값 · 키와, DLQ 사유 코드 일곱을 정한다.
- 문서 상태: 두 DLQ 토픽의 이름 · 파티션 수 · 소비자 그룹 이름이 미정이다(G-01 담당). 그 밖은 확정이다.
- 검수할 때 볼 것:
  - 토픽 표의 생산 · 소비 칸의 파트가 WBS와 같은가(리플레이 스크립트 WBS 5.1.2 · 알림 처리 작업 WBS 4.3.1).
  - 사유 코드 일곱이 어느 DLQ로 가는지가 [토픽](#토픽-topic-list)과 [처리 실패 메시지 — DLQ](#처리-실패-메시지--dlq-topic-dlq)에서 같은가.
  - 미정 셋의 정하는 사람이 맞는가([설정](#설정)).

## 토픽 {#TOPIC-List}
제목 끝의 `{#TOPIC-List}` — 이 절의 이름표다. 다른 문서의 `[[TOPIC-List]]`이 이 절을 가리킨다.

| 토픽 | 생산 | 소비 | 메시지 값 | 메시지 키 |
|---|---|---|---|---|
| `logs.raw.trail` | 수집 · 정규화 파트(수집 에이전트) · 수집 · 정규화 파트와 스트림 · 탐지 파트(리플레이 스크립트 — WBS 5.1.2, `G-15_Replay.md`)(둘 다 수집 엔드포인트로 직접 넣는다) | 수집 · 정규화 파트(NiFi 정규화) | 용어([[TERM]] — 기본 설계서 [용어](02_DevSpec.md#용어-term))의 원본 로그 한 건의 바이트 그대로. 로그 소스는 cloudtrail이다 — 토픽이 말한다 | 두지 않는다 |
| `logs.raw.waf` | 수집 · 정규화 파트(수집 에이전트) | 수집 · 정규화 파트(NiFi 정규화) | 위와 같다. 로그 소스는 aws_waf다 | 두지 않는다 |
| `logs.raw.juice` | 수집 · 정규화 파트(Fluent Bit) | 수집 · 정규화 파트(NiFi 정규화) | Fluent Bit kafka 출력의 레코드 하나(읽은 시각 · 파일 경로 · 오프셋 · 로그 줄 — `G-24_WebLog.md`). 로그 소스는 web이다 | 두지 않는다 |
| `logs.normalized` | 수집 · 정규화 파트(NiFi 정규화) | 수집 · 정규화 파트(NiFi 적재) · 스트림 · 탐지 파트(탐지 작업) | 용어([[TERM]] — 기본 설계서 [용어](02_DevSpec.md#용어-term))의 정규화 이벤트 하나 | 출발지, 없으면 로그를 낸 자원 |
| `alerts.new` | 스트림 · 탐지 파트(탐지 작업) | 스트림 · 탐지 파트 · 백엔드 파트(알림 처리 작업 — WBS 4.3.1) · ML 파트(ML 서비스 — 정탐 확률 계산) | 용어([[TERM]] — 기본 설계서 [용어](02_DevSpec.md#용어-term))의 탐지 결과 하나 — 규칙에 걸린 이벤트 한 건마다 하나(건수를 세는 규칙은 기준을 넘을 때 하나). 필드는 알림 필드([[ALERT-Fields]] — 알림 명세 [필드](02-3_Alert.md#필드-alert-fields)) | 규칙 번호 + 그룹 키 값 |
| 정규화 전 DLQ(이름 미정) | 수집 · 정규화 파트(NiFi 정규화) | 사람이 본다 | 원본 + 실패한 단계 + 사유 코드(정규화 실패 — `PARSE_ERROR` · `MISSING_REQUIRED` · `INVALID_VALUE`) | 로그 소스 값 |
| 정규화 후 DLQ(이름 미정) | 수집 · 정규화 파트(NiFi 적재) · 스트림 · 탐지 파트(탐지 작업) · 스트림 · 탐지 파트와 백엔드 파트(알림 처리 작업 — WBS 4.3.1) | 사람이 본다 | 원본(알림 저장 단계는 탐지 결과 메시지) + 실패한 단계 + 사유 코드(적재 · 탐지 · 알림 저장 실패 — `INDEX_REJECTED` · `RULE_ERROR` · `ALERT_INVALID` · `ALERT_SAVE_FAILED`) | 로그 소스 값 |

토픽은 이 일곱뿐이다 — 원본 셋 · 정규화 · 알림 · DLQ 둘(정규화 전 · 후)이다(`../adr/00_공통_결정기록.md` ADR-118).

- 두 DLQ 토픽의 이름은 미정 — 토픽을 처음 만드는 `G-01_Skeleton.md`(로컬 컴포즈) 담당이 정하고 이 표에 적는다.
- `G-03_CloudSkeleton.md`는 같은 이름으로 클라우드에 만든다.
- 요청 · 결과 토픽(`ml.requests` · `ml.results`)은 만들지 않는다.

### raw 토픽
**로그 소스는 토픽으로 가린다.** 로그 소스 값(로그 소스([[EVT-Source]] — 이벤트 스키마 [로그 소스](02-1_EventSchema.md#로그-소스-evt-source)))마다 raw 토픽이 하나다.

| 로그 소스 | raw 토픽 |
|---|---|
| cloudtrail | `logs.raw.trail` |
| aws_waf | `logs.raw.waf` |
| web | `logs.raw.juice` |

- 보내는 쪽은 자기 로그 소스의 토픽에만 넣는다.
- 정규화는 읽은 토픽으로 로그 소스를 정한다. 레코드 헤더와 메시지 키는 붙어 있어도 보지 않는다.
- 다른 로그 소스의 본문이 들어오면 그 토픽의 로그 소스로 정규화하다 실패해 DLQ로 간다.
- 그때의 사유는 JSON이면 `MISSING_REQUIRED`, JSON이 아니면 `PARSE_ERROR`다(2026-12-06 로컬 재검증 · `38_v0.26_변경기록_1206.md` 3절).

**값은 원본 바이트 그대로 둔다.**

- `event_id`는 원본 바이트로 계산한다. 값에 다른 것을 덧붙이면 계산할 때 다시 떼어 내야 한다(2026-12-03 로컬 검증).
- 로그 소스는 토픽이, 받은 시각은 Kafka 레코드 타임스탬프가 말한다.

**메시지 키를 두지 않는다.**

- 로그 소스는 토픽이 말한다.
- 키를 로그 소스 값으로 고정하면 한 토픽의 메시지가 모두 한 파티션에 몰린다.

**보내는 쪽이 직접 넣는다(데이터 흐름도 v3).**

- 보내는 쪽 셋이 관제 대상 VPC에서 인터넷 · 수집 엔드포인트(NLB)를 거쳐 raw 토픽에 직접 넣는다.
- NiFi에는 수신 흐름이 없고 raw 토픽을 소비자로 읽는다.
- 그래서 NiFi가 내려가 있어도 원본은 토픽에 쌓이고, NiFi가 돌아오면 그 자리부터 읽는다.
- 바깥에서 닿는 리스너와 클러스터 안의 리스너는 따로 둔다(`G-03_CloudSkeleton.md`).

### 정규화 토픽과 알림 토픽
**정규화 토픽의 키를 출발지로 두는 이유.**

- 같은 출발지의 이벤트가 같은 파티션에 순서대로 들어가야 건수를 세는 탐지가 정확하다.

**알림 토픽(`alerts.new`)의 메시지.**

- 대표 규칙 · 걸린 규칙 목록(`matched_rules`) · 그룹 키 값 · 위험 등급 · 발생 시각(`occurred_at`) · 탐지 결과 식별자(`detection_id`)를 싣는다(알림 필드([[ALERT-Fields]] — 알림 명세 [필드](02-3_Alert.md#필드-alert-fields))).
- 알림 처리 작업은 한 건을 알림 한 건으로 저장한다. 탐지 결과 식별자가 같은 것은 한 번만 저장한다.
- 알림 그룹핑은 고도화다(`G-20_OpenAlert.md`).

**ML 서비스(ADR-118).**

- ML 서비스는 `alerts.new`만 읽는다. 알림 처리 작업과 다른 소비자 그룹으로 따로 읽는다.
- 계산한 값은 PostgreSQL의 알림 행에 쓴다. 결과를 토픽으로 내지 않는다(`G-36_MLProbability.md`).
- 2차 탐지(규칙이 놓친 것을 ML이 찾는 것)는 하지 않는다.

### 같은 로그가 두 번 들어 있을 수 있다
- raw 토픽과 정규화 토픽에는 같은 로그가 두 번 들어 있을 수 있다.
- 보내는 쪽이 브로커의 확인(ack)을 받지 못한 건을 재전송 때문이다.
- 토픽에서는 지우지 않는다. 적재는 `event_id`로, 알림 저장은 `detection_id`로 가린다(`02-1_EventSchema.md` 이벤트 식별자와 중복([[EVT-Id]] — 이벤트 스키마 [이벤트 식별자와 중복](02-1_EventSchema.md#이벤트-식별자와-중복-evt-id))).

### 바깥 리스너의 접근 제한
- 바깥 리스너에는 계정 인증(SASL)과 토픽별 권한(ACL)을 넣지 않는다(팀 결정).
- 접근 제한은 NLB 보안 그룹 하나다.
- 허용한 주소(수집 에이전트 서버)에서는 일곱 토픽 모두에 쓰고 읽을 수 있다. 남는 위험이다(기본 설계서 TH-5).
- 그래서 "쓰기 권한이 없다"는 오류는 생기지 않는다.

### 설정
| 설정 | 값 | 비고 |
|---|---|---|
| 복제 수 | 3 | 브로커 3대(Kafka 4.3.2 · KRaft — 버전의 정본은 기본 설계서 [구성요소와 버전](02_DevSpec.md#구성요소와-버전)). 보내는 쪽은 `acks=all`로 확인을 받는다 |
| 보관 | 24시간 | 디스크가 브로커마다 15GB이고 클러스터를 매일 지운다. 오래 두는 것은 Elasticsearch가 맡는다 |
| 토픽 자동 생성 | 끔(`auto.create.topics.enable=false`) | 일곱 토픽은 기동 절차가 만든다(ADR-118). 만드는 일은 `G-03_CloudSkeleton.md`의 범위다 `[초안 — 인프라 · 수집 담당 확인]` |
| 파티션 수 · 소비자 그룹 이름 | 정하지 않았다 | 스트림 · 탐지 파트가 정해 이 표에 더한다. 바꾸면 전후 처리량을 적는다 |

**토픽 자동 생성을 끄는 이유.**

- 켜 두면 보내는 쪽이 토픽 이름을 틀리게 적어도 오류 없이 새 토픽이 생긴다. 로그가 거기에 쌓여 사라진 것처럼 보인다.
- 꺼 두어야 "없는 토픽" 오류가 나고 보내는 쪽이 경보를 낸다(`G-23_NoLoss.md`).

**미정.**

- 두 DLQ 토픽의 이름 — G-01 담당이 정한다.
- 파티션 수 · 소비자 그룹 이름 — 스트림 · 탐지 파트가 정한다.
- `alerts.new`를 읽는 ML 서비스의 소비자 그룹 이름 — ML 담당이 정한다. 알림 처리 작업의 그룹과 달라야 한다.

## 처리 실패 메시지 — DLQ {#TOPIC-DLQ}
제목 끝의 `{#TOPIC-DLQ}` — 이 절의 이름표다. 다른 문서의 `[[TOPIC-DLQ]]`이 이 절을 가리킨다.

정규화 · 적재 · 탐지 · 알림 저장에 실패한 메시지는 DLQ로 보내고 다음 메시지로 넘어간다. 멈추지 않는다.

DLQ는 둘이다(ADR-118). 두 토픽의 이름은 미정이다([토픽](#토픽-topic-list)).

| 실패 | 가는 곳 |
|---|---|
| 정규화 실패(원본을 읽거나 바꾸지 못함) | 정규화 전 DLQ |
| 적재 · 탐지 · 알림 저장 실패 | 정규화 후 DLQ |

두 DLQ는 메시지 모양이 같다. 값은 UTF-8 JSON 객체 하나이고 필드는 아래 셋뿐이다(ADR-145).

| 담는 것 | 필드 | 타입 | 값 |
|---|---|---|---|
| 실패한 단계 | `stage` | 문자열 | `normalize`(정규화) · `index`(적재) · `detect`(탐지) · `alert_save`(알림 저장) 가운데 하나 |
| 사유 코드 | `reason` | 문자열 | 아래 사유 코드 일곱 가운데 하나 |
| 원본 | `original` | 문자열 | 실패한 단계가 읽은 메시지 값. 정규화는 raw 토픽의 값, 적재 · 탐지는 정규화 이벤트, 알림 저장은 탐지 결과 메시지다 |

```json
{"stage": "alert_save", "reason": "ALERT_SAVE_FAILED", "original": "{\"detection_id\": \"...\"}"}
```

- `original`은 JSON으로 풀어 넣지 않고 문자열로 넣는다. 읽을 수 없는 원본(`PARSE_ERROR`)도 같은 모양에 담긴다.
- `original`을 꺼내면 받은 메시지 값이 그대로 나온다. 알림 토픽에 다시 넣을 때는 이 문자열을 넣는다.
- 정규화 전 DLQ에 있는 건의 `event_id`는 `original`의 UTF-8 바이트로 계산한다.
- UTF-8이 아닌 바이트가 든 원본은 그 바이트가 대체 문자로 바뀐다. 이런 건은 `event_id`를 다시 계산할 수 없다.
- 실패한 시각은 Kafka 레코드 타임스탬프가 말한다. 레코드 헤더는 두지 않는다.

사유 코드는 아래 일곱이다.

| 사유 코드 | 단계 | 뜻 |
|---|---|---|
| `PARSE_ERROR` | 정규화 | 원본을 읽을 수 없다 |
| `MISSING_REQUIRED` | 정규화 | 필수 필드를 채울 수 없다. 다른 로그 소스의 본문이 잘못된 토픽에 들어온 경우도 대개 이 사유다 |
| `INVALID_VALUE` | 정규화 | 허용 값이 아니다 |
| `INDEX_REJECTED` | 적재 | Elasticsearch가 문서를 거부했다 |
| `RULE_ERROR` | 탐지 | 규칙을 평가하다 오류가 났다 |
| `ALERT_INVALID` | 알림 저장(알림 처리 작업) | 탐지 결과 메시지의 형식이 맞지 않는다(필수 필드가 없거나 허용 값이 아니다). 다시 시도하지 않는다(`G-07_AlertFeed.md`) |
| `ALERT_SAVE_FAILED` | 알림 저장(알림 처리 작업) | 알림과 상태 변경 이력의 저장을 `alert_save_retry`번 다시 시도해도 실패했다(`G-07_AlertFeed.md`) |

- `ALERT_INVALID` · `ALERT_SAVE_FAILED`는 백엔드가 아니라 Spark 알림 처리 작업이 낸다.
- DLQ에서 알림 토픽으로 다시 넣는 것은 `ALERT_SAVE_FAILED`뿐이다. `ALERT_INVALID`는 다시 넣어도 같은 사유로 돌아온다. 탐지 작업을 고친 뒤 탐지부터 다시 돌린다.
- 알림 저장이 롤백된 뒤 건너뛰면 알림이 PostgreSQL에서 사라진다. 그래서 DLQ에 남긴다.
- 사유 `UNKNOWN_SOURCE`는 없다. 로그 소스를 토픽으로 가리므로 모르는 로그 소스가 생기지 않는다.

## 테스트
아래 세 이름은 스토리 파일(`../stories/`)의 인수조건 행으로 닫는다(ADR-123).

- 같은 이름의 행은 스토리 파일에 없고 인수조건 집계(245행)에도 들어가지 않는다.
- 짝은 이름 목록 아래 표에 있다.

test_normalized_topic_carries_schema_events_only
test_failed_message_goes_to_dlq_with_reason
test_pipeline_continues_after_failed_message

| 이 문서의 이름 | 닫는 스토리 행 |
|---|---|
| test_normalized_topic_carries_schema_events_only | `test_collect_cloudtrail_sample_normalizes`(G-04) — 정규화 토픽의 건이 전부 스키마 검사를 통과한다 |
| test_failed_message_goes_to_dlq_with_reason | 사유마다 한 행(아래 "사유마다의 행") |
| test_pipeline_continues_after_failed_message | `test_collect_broken_json_goes_to_dlq`(G-04 — 깨진 한 건 뒤의 정상 한 건이 정규화 토픽에 간다) · `test_detect_rule_error_goes_to_dlq`(G-06) · `test_alert_save_failure_goes_to_dlq`(G-07 — 둘째 건이 저장된다) |

- `test_collect_awswaf_sample_normalizes`(G-13)는 건수 · 로그 소스 값 · DLQ 0건만 본다. 스키마 검사는 Then에 없다.

**사유마다의 행.** `test_failed_message_goes_to_dlq_with_reason`을 닫는 행이다.

- `test_collect_broken_json_goes_to_dlq`(G-04)
- `test_collect_missing_required_goes_to_dlq`(G-04)
- `test_collect_invalid_value_goes_to_dlq`(G-04)
- `test_collect_wrong_topic_body_goes_to_dlq`(G-13)
- `test_load_unknown_field_is_rejected`(G-05 — `INDEX_REJECTED`)
- `test_detect_rule_error_goes_to_dlq`(G-06)
- `test_alert_invalid_message_goes_to_dlq`(G-07 — `ALERT_INVALID`)
- `test_alert_save_failure_goes_to_dlq`(G-07 — `ALERT_SAVE_FAILED`)
