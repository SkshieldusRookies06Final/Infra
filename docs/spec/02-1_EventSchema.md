# 02-1 정규화 이벤트 스키마
> 트리: 부품 · 상위: 02_DevSpec.md — 이 문서는 기본 설계서(`02_DevSpec.md`) 아래의 공통 인터페이스 명세(부품)다. 여러 스토리가 같이 쓰는 정의를 둔다.
> 참조: 이 문서가 따르는 정의 2개. 줄 앞의 대괄호 두 겹은 그 정의의 이름표이고, 본문에서도 같은 이름표로 가리킨다(검사 도구가 읽는다).
> - [[TERM]] 용어(기본 설계서 [용어](02_DevSpec.md#용어-term)) — 이 문서가 쓰는 것: 정규화 이벤트 · 원본 로그 · 로그 소스 · raw 토픽 · 데이터 보강 · 차단 IP 목록 · 오프셋 · 재전송 · 중복 · 건수(`event_count`) · 리플레이 · 위험 등급 · 탐지 작업 · DLQ · Elasticsearch · 브로커의 확인(ack)
> - [[NFR]] 비기능 목표(기본 설계서 [비기능 목표](02_DevSpec.md#비기능-목표-nfr)) — 이 문서가 쓰는 것: 수집 지연([수집 지연을 재는 법](02_DevSpec.md#수집-지연을-재는-법))의 끝점은 `ingested_at`이 아니라 Elasticsearch에 저장된 때다

**한눈에**

- 하는 일: 정규화 이벤트 하나의 필드 24개(필수 8개) · 로그 소스 값 셋 · 이벤트 식별자를 만드는 법을 정한다.
- [필드](#필드-evt-fields)의 표가 `seams/event-schema.json`의 원본이다.
- 문서 상태: 확정이다.
- 검수할 때 볼 것:
  - 필드 표의 이름 · 타입 · 필수 · 허용 값이 `seams/event-schema.json`과 같은가.
  - [필드의 세부](#필드의-세부) · [데이터 보강](#데이터-보강)의 보강 값(자산을 찾는 필드 · 중요도 값 · 국가 · 내부 여부 필드)이 G-04 [데이터 보강 (RQ-7)](G-04_CollectCloudTrail.md#데이터-보강-rq-7)과 같은가.
  - [테스트](#테스트)의 짝 없는 이름 둘을 닫을 스토리가 정해졌는가.

## 필드 {#EVT-Fields}
제목 끝의 `{#EVT-Fields}` — 이 절의 이름표다. 다른 문서의 `[[EVT-Fields]]`이 이 절을 가리킨다.

용어([[TERM]] — 기본 설계서 [용어](02_DevSpec.md#용어-term))의 정규화 이벤트 하나는 아래 필드를 가진 JSON 객체다.

- 이 표가 `seams/event-schema.json`의 원본이다. 표가 바뀌면 같은 PR에서 그 파일도 바뀐다.
- 표에 없는 필드는 보내지 않는다.
- 필드는 24개이고 필수는 8개다.

| 필드 | 타입 | 필수 | 허용 값·형식 | 뜻 |
|---|---|---|---|---|
| event_id | string | 예 | 원본에서 계산한 해시(이벤트 식별자와 중복([[EVT-Id]] — [이벤트 식별자와 중복](#이벤트-식별자와-중복-evt-id))) | 같은 원본이면 같은 값. 재전송돼 두 번 들어온 로그를 가리고, 유실을 대조하는 열쇠([이벤트 식별자와 중복](#이벤트-식별자와-중복-evt-id)) |
| @timestamp | string | 예 | ISO 8601 UTC | 원본 로그가 일어난 시각 |
| event_count | integer | 예 | 1 | 이 이벤트가 대표하는 원본 건수. 원본을 합치지 않으므로 항상 1 |
| ingested_at | string | 예 | ISO 8601 UTC | 정규화한 시각(정규화 토픽에 넣기 직전). 탐지 지연의 시작점으로 쓴다 |
| source_type | string | 예 | 로그 소스([[EVT-Source]] — [로그 소스](#로그-소스-evt-source)) | 로그 소스 종류 |
| host | string | 예 | | 로그를 낸 자원 |
| action | string | 아니오 | allow · deny · success · failure | 결과 |
| event_name | string | 아니오 | | 무슨 일인가 |
| http_method | string | 아니오 | | 웹 요청의 메서드 |
| url_path | string | 아니오 | | 웹 요청의 주소 |
| url_query | string | 아니오 | | 웹 요청의 쿼리 문자열 |
| rule_labels | array | 아니오 | 문자열 목록 | 걸린 규칙 표시. 비어 있으면 걸린 규칙이 없다 |
| src_ip | string | 아니오 | 원본 문자열 그대로(IP가 아닐 수 있다 — ADR-131) | 출발지 |
| dst_ip | string | 아니오 | IP | 목적지 |
| dst_port | array | 아니오 | 정수 목록 · 항목마다 0~65535 | 목적지 포트. 보안 그룹에 인바운드를 더하는 계정 활동에서는 연 포트들을 넣는다(ADR-137) |
| user | string | 아니오 | | 행위 계정 |
| user_type | string | 아니오 | | 행위 계정의 종류(예: Root · IAMUser · AssumedRole) |
| cloud_account | string | 아니오 | 숫자 12자리 | AWS 계정 |
| cloud_region | string | 아니오 | | AWS 리전 |
| src_country | string | 아니오 | 국가 코드 두 글자 | 출발지 국가. 정규화가 GeoIP에서 찾아 붙인다 |
| asset_name | string | 아니오 | | 자산 이름. 정규화가 자산 테이블(PostgreSQL)에서 찾아 붙이는 관제 대상 자원의 이름 |
| asset_criticality | string | 아니오 | `high` · `medium` · `low` 가운데 하나 | 자산 중요도. 자산 테이블의 중요도를 `asset_name`과 함께 붙인다 |
| message | string | 예 | | 사람이 읽는 한 줄 |
| raw | string | 예 | | 원본 로그 한 건(web은 로그 줄 — [이벤트 식별자와 중복](#이벤트-식별자와-중복-evt-id)) |

### 필드의 세부
**`ingested_at`.**

- 수집 지연의 끝점(Elasticsearch에 저장된 때)은 이 값이 아니다. 시험 도구가 Elasticsearch를 조회해 잰다(`02_DevSpec.md` 비기능 목표([[NFR]] — 기본 설계서 [비기능 목표](02_DevSpec.md#비기능-목표-nfr))).

**`rule_labels`.**

- 두 가지 표시가 들어간다. 웹 방화벽(AWS WAF)이 붙인 표시와, 정규화가 붙이는 차단 IP 표시다.
- 정규화는 aws_waf의 deny 기록 가운데 출발지가 차단 IP 목록(PostgreSQL)에 있는 것에 차단 IP 표시를 붙인다(ADR-125).
- 표시 값과 붙이는 로그 소스는 `G-13_CollectWaf.md`가 정한다.
- 탐지 규칙은 표시의 앞부분으로 웹 방화벽의 표시와 우리 표시를 가른다.

**`dst_port`.**

- 보안 그룹 변경의 연 포트를 정수 목록으로 넣는다. 원본의 권한 항목마다 시작 포트(`fromPort`) 하나다.
- 원본 순서로 넣고 같은 값은 한 번만 넣는다.
- 포트를 범위로 열면 시작 포트만 넣는다. 범위 전체는 나타내지 않는다.
- 모든 프로토콜(`-1`) · ICMP · 포트가 없는 항목은 넣지 않는다. 남는 것이 없으면 비운다.
- 목록으로 두는 것은 포트 여럿을 한 번에 연 기록이 "22번을 연 기록" 검색에서 빠지지 않게 하려는 것이다.
- 옮기는 규칙은 `G-04_CollectCloudTrail.md`가 정한다.

**`src_ip`.**

- 형식 검사를 하지 않고 원본의 출발지 값을 문자열 그대로 담는다(ADR-131). CloudTrail의 출발지 자리에는 AWS 서비스 이름 같은 IP가 아닌 값이 올 수 있다.
- 색인 타입은 keyword다. 출발지의 대역 조회는 하지 않는다(`G-05_Load.md`).

**`user`.**

- 리플레이한 CloudTrail 기록은 행위 계정을 바꿔 넣는다. `G-15_Replay.md`가 정한다.
- `src_ip`를 바꿔 넣는 경우는 없다.
- 리플레이분임을 나타내는 필드는 두지 않는다.

**`user_type`.**

- CloudTrail 원본의 `userIdentity.type` 값을 그대로 담는다(예: Root · IAMUser · AssumedRole).
- 다른 로그 소스에서는 비운다.
- 루트 계정 사용 규칙(R-003)이 쓰는 값이다.

**`src_country`.**

- GeoIP는 GeoLite2 국가 CSV를 넣은 PostgreSQL 테이블이다. 출발지 주소가 든 대역으로 찾는다(RQ-7).
- 찾지 못하거나 조회가 실패하면 비운다.
- AWS WAF 원본의 국가 값(`httpRequest.country`)은 쓰지 않는다. 국가는 로그 소스와 상관없이 GeoIP에서 찾는다(G-04 [데이터 보강 (RQ-7)](G-04_CollectCloudTrail.md#데이터-보강-rq-7)).

**`asset_name` · `asset_criticality`.**

- 둘 다 필수가 아니다. `seams/event-schema.json`에도 선택 필드로 들어 있다.
- 찾지 못하거나 조회가 실패하면 비우고 계속한다.
- 자산은 이벤트의 `host` 값으로 자산 테이블에서 찾는다. 정확히 같은 값만 찾는다(G-04 [데이터 보강 (RQ-7)](G-04_CollectCloudTrail.md#데이터-보강-rq-7)).
- 중요도는 글자 값이다. Elasticsearch의 색인 타입은 자산 이름 필드와 같이 keyword다(`G-05_Load.md`).
- 중요도는 `high` · `medium` · `low` 가운데 하나다(G-04 [데이터 보강 (RQ-7)](G-04_CollectCloudTrail.md#데이터-보강-rq-7)). 알림의 위험 등급과 다른 값이다.

### 데이터 보강
데이터 보강(자산 · 국가 · 차단 IP 목록 표시)은 필수다(RQ-7).

- 정규화가 PostgreSQL의 자산 · GeoIP · 차단 IP 목록에서 찾아 붙이고 Redis에 캐시한다(`G-04_CollectCloudTrail.md`).

| 보강 | 두는 필드 |
|---|---|
| 자산(이름 · 중요도) | `asset_name` · `asset_criticality` |
| 국가 | `src_country` |
| 차단 IP 목록 표시 | `rule_labels` |

- 자산 필드의 이름을 바꾸려면 G-04 담당이 바꾸고 이 표 · `seams/event-schema.json` · 설계 문서를 같이 고친다.
- 마지막으로 본 시각 필드는 두지 않는다. 원본 이벤트 그룹핑을 하게 되면 더한다.
- 내부 여부 필드는 두지 않는다. 내부 주소를 보는 탐지 규칙이 없다(G-04 [데이터 보강 (RQ-7)](G-04_CollectCloudTrail.md#데이터-보강-rq-7)).

### 스키마 파일에 없는 제약 넷
표의 네 제약은 `seams/event-schema.json`에 없다(`41_전체_검증_결과_1206.md`).

- `cloud_account`의 숫자 12자리
- `src_country`의 두 글자
- `rule_labels`의 항목 타입(문자열)
- `dst_port`의 항목 타입(정수)과 범위(0~65535)

스키마 파일은 네 필드의 타입만 본다. 그래서 `check-events.mjs`는 이 넷을 잡지 못한다.
파일에 넣을지는 스크립트가 그 키워드를 읽는지 본 뒤에 정한다.

## 로그 소스 {#EVT-Source}
제목 끝의 `{#EVT-Source}` — 이 절의 이름표다. 다른 문서의 `[[EVT-Source]]`이 이 절을 가리킨다.

`source_type`: cloudtrail, aws_waf, web.

| 값 | 로그 소스 | 범위 |
|---|---|---|
| cloudtrail | AWS 계정 활동 | 필수 |
| aws_waf | AWS WAF 웹 요청 기록 | 필수 |
| web | Juice Shop 서버의 웹 접속 로그 | 필수 |

- 허용 값은 이 셋이다. modsec(ModSecurity 기록 리플레이)는 로그 소스 값이 아니다.
- 통과된 웹 공격의 흐름은 GoTestWAF로 만든 실제 AWS WAF 로그(aws_waf)로 보인다(`G-18_GoTestWaf.md`).
- 로그 소스는 raw 토픽으로 가린다(`02-2_Topics.md`).

| 로그 소스 | raw 토픽 |
|---|---|
| cloudtrail | `logs.raw.trail` |
| aws_waf | `logs.raw.waf` |
| web | `logs.raw.juice` |

## 이벤트 식별자와 중복 {#EVT-Id}
제목 끝의 `{#EVT-Id}` — 이 절의 이름표다. 다른 문서의 `[[EVT-Id]]`이 이 절을 가리킨다.

`event_id`가 같으면 같은 로그로 본다.

- 보내는 쪽은 브로커의 확인(ack)을 받아야 오프셋을 넘긴다.
- 그래서 확인을 놓친 건은 재전송하지고 같은 로그가 두 번 들어올 수 있다(적어도 한 번 전달).

### 만드는 법
정규화가 만든다. 값은 SHA-256의 16진수 문자열이다.

| 로그 소스 | `event_id`의 입력 | `raw`에 두는 것 |
|---|---|---|
| cloudtrail · aws_waf | `source_type` + 줄바꿈 + `raw` | 받은 원본 한 건의 바이트 그대로 |
| web | `source_type` + 줄바꿈 + 파일 경로 + 줄바꿈 + 오프셋 + 줄바꿈 + 로그 줄 | 로그 줄 |

- 로그 소스 값을 넣는 이유: 다른 로그 소스의 원본이 우연히 같아도 섞이지 않게 한다.
- web만 다른 이유: Fluent Bit의 kafka 출력이 읽은 시각(`@timestamp`)을 레코드에 넣고 끌 수 없다.
- 받은 바이트로 계산하면 같은 줄을 다시 읽을 때 값이 달라진다(`37_로컬_재검증_결과.md` 4절 · 8절).
- 2026-12-03 로컬 검증(5번)에서 아래 셋을 확인했다.
  - 같은 원본이면 같은 값이다.
  - 로그 소스만 다르면 다른 값이다.
  - 밖에서 계산한 값과 같다.

### 같은 로그를 가르는 값
| 로그 소스 | 같은 로그가 다른 식별자를 갖게 하는 값(원본 안에 있음) | 주의 |
|---|---|---|
| cloudtrail | 원본 레코드의 `eventID` | 없음 |
| aws_waf | 원본의 `httpRequest.requestId` | 없음 |
| cloudtrail(리플레이) | 리플레이 스크립트가 바꾼 시각 · 계정 번호 · 행위 계정 | 리플레이 스크립트는 바꾼 줄을 리플레이 실행마다 한 번만 만들고, 다시 보낼 때는 같은 바이트를 보낸다(`G-15_Replay.md`) |
| web | Fluent Bit tail 입력이 붙이는 파일 경로(`Path_Key`)와 오프셋(`Offset_Key`) | 접속 로그에는 고유 ID가 없어 두 값을 계산에 넣는다(`G-24_WebLog.md`) |

- 리플레이: 다시 보낼 때 시각을 새로 넣으면 식별자가 달라져 중복을 못 가린다.
- web: 같은 초 · 같은 주소 · 같은 요청이면 줄이 똑같아 하나로 합쳐질 수 있다. 그래서 두 값을 계산에 넣는다.
- web: Fluent Bit가 넣는 읽은 시각(`@timestamp`)은 계산에 넣지 않고 `raw`에도 두지 않는다.

### 쓰는 곳
| 단계 | 하는 일 | 정의 위치 |
|---|---|---|
| 적재 | `event_id`를 Elasticsearch의 문서 ID로 쓴다. 같은 식별자가 다시 오면 덮어써 문서는 하나다 | `G-05_Load.md` |
| 탐지 | 중복을 지우지 않는다. `event_id`가 같으면 탐지 결과의 `detection_id`가 같아, 알림 처리 작업이 한 번만 저장한다(ADR-150). 건수를 세는 규칙은 같은 창 안에서 한 번만 센다(ADR-151) | `G-06_DetectEngine.md` · `G-25_Threshold.md` |
| 유실 대조 | 보낸 원본의 `event_id`가 Elasticsearch(문서 ID)나 DLQ 둘 가운데 한 곳에는 빠짐없이 있는지 본다 | `02_DevSpec.md` [비기능 목표](02_DevSpec.md#비기능-목표-nfr) |

**적재.**

- 일자별 색인은 `@timestamp`로 고른다(받은 날이 아니라 일어난 날). 날짜는 한국 시각으로 자른다.

**탐지.**

- 탐지 작업은 `event_id`로 이벤트를 지우지 않고, 이벤트 시각 워터마크도 두지 않는다(G-06 [중복 제거는 알림 처리 작업이 한다](G-06_DetectEngine.md#중복-제거는-알림-처리-작업이-한다-팀-결정-d-19)).
- 그래서 늦게 온 이벤트도 규칙에 닿는다.
- Spark 식에서 열 이름 `@timestamp`는 역따옴표로 감싼다.
- 감싸지 않으면 Spark 3.5.1이 SQL 식별자로 읽어 `PARSE_SYNTAX_ERROR`가 난다(2026-12-03 로컬 검증).

**유실 대조.**

- DLQ 둘은 정규화 전 · 후다(ADR-118). DLQ에 있는 건의 `event_id`는 원본에서 계산한다.
- DLQ의 원본은 메시지의 `original` 문자열이다(`02-2_Topics.md` [처리 실패 메시지 — DLQ](02-2_Topics.md#처리-실패-메시지--dlq-topic-dlq) · ADR-145). UTF-8이 아닌 바이트가 든 원본은 다시 계산할 수 없어 대조에서 없는 것으로 나온다. 그런 건은 사람이 DLQ에서 확인한다.
- 같은 식별자는 한 번으로 센다.
- 보낸 식별자 목록은 시험 도구가 이 절의 식으로 밖에서 만든다.
- raw 토픽의 건수는 재전송한 것을 포함하므로 대조에 쓰지 않는다.

## 테스트
아래 일곱 이름은 스토리 파일(`../stories/`)의 인수조건 행으로 닫는다(ADR-123).

- 같은 이름의 행은 스토리 파일에 없고 인수조건 집계(245행)에도 들어가지 않는다.
- 짝은 이름 목록 아래 표에 있다.
- 짝이 없는 이름은 계획 회의에서 닫을 스토리를 정한다.

test_event_required_fields_have_values
test_event_enum_values_only
test_event_rejects_unknown_field
test_event_count_is_one
test_event_id_same_for_same_raw
test_event_id_differs_by_source_type
test_event_id_differs_for_same_web_line_at_other_offset

| 이 문서의 이름 | 닫는 스토리 행 |
|---|---|
| test_event_required_fields_have_values | `test_collect_missing_required_goes_to_dlq`(G-04 — 필수 값이 빠지면 DLQ) · `test_collect_cloudtrail_sample_normalizes`(G-04) — 견본이 스키마 검사를 통과한다 |
| test_event_enum_values_only | `test_collect_invalid_value_goes_to_dlq`(G-04) |
| test_event_rejects_unknown_field | `test_load_unknown_field_is_rejected`(G-05) |
| test_event_count_is_one | 짝 없음 |
| test_event_id_same_for_same_raw | `test_collect_same_log_twice_has_same_id`(G-04) |
| test_event_id_differs_by_source_type | 짝 없음 |
| test_event_id_differs_for_same_web_line_at_other_offset | `test_collect_web_same_line_twice_is_two_events`(G-24) |

- `test_collect_awswaf_sample_normalizes`(G-13)는 정규화 토픽 건수 · 로그 소스 값 · DLQ 0건만 본다. 스키마 검사는 Then에 없다.
