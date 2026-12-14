# G-01 워킹 스켈레톤 — 로그 한 건이 수집 엔드포인트에서 검색 화면까지 간다
> 트리: 하위 · 상위: 02_DevSpec.md — 이 문서는 기본 설계서(`02_DevSpec.md`) 아래의 스토리 명세다. 기본 설계서가 정한 것을 따르고, 새로 정하지 않는다.
<!-- 틀: 다 채우면 이 줄을 지운다 -->
스토리 담당: 황인찬(12/09 스토리 분배) · 파트: 인프라 파트 · 전원 · 백엔드 파트 · 스트림 · 탐지 파트(테이블 넷의 스키마 — WBS 3.1.3) · 릴리즈 R1 · 우선순위 필수 · 인수조건: 초안 2행 · 에픽: RQ-32 토픽 기반 파이프라인 · 관련 RQ: RQ-7 · RQ-9

**한눈에**

- 하는 일: 로컬 컴포즈를 한 번 올리면 견본 한 건이 수집 엔드포인트에서 검색 화면까지 간다.
- 함께 맡는 것: PostgreSQL 테이블 넷의 스키마 · 게이트웨이와 인증 서비스 컨테이너 기동.
- 닫는 조건: 인수조건 2행 통과 + 팀원 전원이 한 번씩 직접 돌려 확인(팀 결정 D-09).
- 문서 상태: [이 기능이 하는 일](#이-기능이-하는-일)과 인수조건은 초안이다. [엔드포인트](#엔드포인트) · [규칙](#규칙) · [예외](#예외) · [화면 상태](#화면-상태)와 [결정과 이유](#결정과-이유)는 담당이 채운다.
- 검수할 때 볼 것:
  - 범위와 범위 밖이 G-02 · G-03 · G-04 · G-07과 겹치지 않는가.
  - 테이블 넷의 칸을 정하는 스토리(G-06 · G-04 · G-31)가 맞는가.
  - 정하지 못한 것 일곱 줄의 정하는 사람이 맞는가.

참고 초안은 `docs/drafts/02-14_Ops.md`다. 옛 내용이 남아 있으니 그대로 옮기지 않는다. 다르면 이 문서가 맞다.

- 초안에 남은 옛 내용: HTTPS 수집(NiFi ListenHTTP) · Kafka "4.2 이상" · Redis 미종결 알림 키를 다시 채우는 절차 · `X-Role`.
- 초안은 로드밸런서 컨트롤러와 인증서를 "정하지 않았다"로 둔다. 이 둘은 정해져 있다(G-03 [로드밸런서와 인증서](G-03_CloudSkeleton.md#로드밸런서와-인증서)).

## 따르는 정의의 내용
기본 설계서와 공통 명세(이벤트 스키마 · 토픽 명세 · 알림 명세)에서 이 문서가 쓰는 용어와 정의의 내용이다. 다른 문서를 찾아가지 않아도 된다. 스토리 파일(`../stories/G-01*.md`)의 "이 스토리를 만드는 데 필요한 것"을 모았다. 정본과 다르면 정본이 맞다.

**용어.**

| 용어 | 뜻 | 쓰는 스토리 |
|---|---|---|
| 수집 엔드포인트 | 관제 시스템이 밖에서 원본 로그를 받는 곳. Kafka 바깥 리스너의 포트다(클라우드에서는 NLB가 연다). 허용한 주소에서만 닿는다 | G-01 |
| raw 토픽 | 로그 소스마다 하나씩 둔 Kafka 토픽 셋 — `logs.raw.trail`(cloudtrail) · `logs.raw.waf`(aws_waf) · `logs.raw.juice`(web). 로그 소스는 토픽으로 가린다 | G-01 |
| 정규화 이벤트 | 원본 로그 한 건을 공통 스키마의 필드로 옮긴 JSON 하나. 원본 로그도 필드(`raw`) 하나로 함께 담고, 데이터 보강의 필드가 붙는다 | G-01 |
| 데이터 보강 | NiFi 정규화가 이벤트에 자산 · 출발지 국가 · 차단 IP 목록 표시를 붙이는 일. 값은 PostgreSQL에서 찾고 자주 찾는 값은 Redis에 캐시한다 | G-01 |
| 게이트웨이 · 서비스 | 게이트웨이(Spring Cloud)는 화면의 요청을 받아 토큰을 확인하고 맡은 서비스로 보낸다. 그 뒤의 Spring Boot 서비스 넷(인증 · 알림 · 이벤트 검색 · 보고·검증)이 "서비스 넷"이다 | G-01 |

**지켜야 하는 정의.** 이 문서 [이 기능이 하는 일](#이-기능이-하는-일)에 있는 것은 뺐다.

| 무엇 | 내용 | 정본 | 쓰는 스토리 |
|---|---|---|---|
| 구성요소와 버전 | NiFi 2.13.0 · Kafka 4.3.2(KRaft · 주키퍼 없음) · Spark 3.5.1 · Redis 6.2.14 · Elasticsearch 7.10.0-oss · Kibana 7.10.1-oss · PostgreSQL 10.13. NiFi에는 수신 흐름(ListenHTTP)이 없다 | 기본 설계서 [구성요소와 버전](02_DevSpec.md#구성요소와-버전) | G-01 |
| 개발 환경 | 로컬 컴포즈로 전 구간을 띄운다. 구성요소와 버전은 클라우드와 같고 복제 수만 1이다. AWS(CloudWatch Logs · S3)는 LocalStack 4.14.0으로 흉내 낸다(그 뒤 판은 인증 토큰 없이 기동을 거부한다) | 기본 설계서 [실행 환경](02_DevSpec.md#실행-환경-env) · [개발 환경](02_DevSpec.md#개발-환경) | G-01 |
| 로컬의 접점 | 로컬에는 로드밸런서와 Ingress가 없다. 게이트웨이와 Kafka 바깥 리스너에 바로 붙는다 | 기본 설계서 [개발 환경](02_DevSpec.md#개발-환경) | G-01 |
| 토픽 일곱 | `logs.raw.trail` · `logs.raw.waf` · `logs.raw.juice` · `logs.normalized` · `alerts.new` · 정규화 전 DLQ · 정규화 후 DLQ. 이 일곱뿐이다. 두 DLQ의 이름은 미정이다(이 스토리 담당이 정한다) | 토픽 명세 [토픽](02-2_Topics.md#토픽-topic-list) | G-01 |
| `logs.raw.trail` | cloudtrail raw 토픽. 값은 원본 로그 한 건의 바이트를 그대로 담는다. 메시지 키와 레코드 헤더는 두지 않는다. NiFi 정규화가 읽는다 | 토픽 명세 [토픽](02-2_Topics.md#토픽-topic-list) · [raw 토픽](02-2_Topics.md#raw-토픽) | G-01 |
| 로그 소스 판정 | 정규화는 읽은 토픽으로 로그 소스를 정하고 헤더와 키는 보지 않는다. 다른 로그 소스의 본문이 들어오면 정규화 전 DLQ로 간다(JSON이면 `MISSING_REQUIRED`, 아니면 `PARSE_ERROR`) | 토픽 명세 [raw 토픽](02-2_Topics.md#raw-토픽) | G-01 |
| `logs.normalized` | 정규화 이벤트 하나가 메시지 하나다. NiFi 정규화가 쓰고 NiFi 적재와 탐지 작업이 읽는다. 메시지 키는 출발지, 없으면 로그를 낸 자원이다 | 토픽 명세 [토픽](02-2_Topics.md#토픽-topic-list) | G-01 |
| 토픽 설정 | 토픽 자동 생성은 끈다(`auto.create.topics.enable=false`). 일곱 토픽은 기동 절차가 만든다. 보관 24시간. 보내는 쪽은 `acks=all`로 확인을 받는다 | 토픽 명세 [설정](02-2_Topics.md#설정) | G-01 |
| 정규화 전 DLQ | 정규화 실패를 버리지 않고 보낸다. 값은 원본 + 실패한 단계 + 사유 코드(`PARSE_ERROR` · `MISSING_REQUIRED` · `INVALID_VALUE`). 키는 로그 소스 값. 보낸 뒤 다음 메시지로 넘어간다 | 기본 설계서 [공통 기본값](02_DevSpec.md#공통-기본값) · 토픽 명세 [토픽](02-2_Topics.md#토픽-topic-list) · [처리 실패 메시지 — DLQ](02-2_Topics.md#처리-실패-메시지--dlq-topic-dlq) | G-01 |
| 정규화 후 DLQ | 적재 · 탐지 · 알림 저장 실패를 보낸다. 사유 코드는 `INDEX_REJECTED`(적재) · `RULE_ERROR`(탐지) · `ALERT_SAVE_FAILED`(알림 저장). 키는 로그 소스 값 | 토픽 명세 [토픽](02-2_Topics.md#토픽-topic-list) · [처리 실패 메시지 — DLQ](02-2_Topics.md#처리-실패-메시지--dlq-topic-dlq) | G-01 |
| Elasticsearch의 색인 | 정규화 이벤트를 하루에 색인 하나(한국 날짜)에 둔다. 이벤트 식별자를 문서 ID로 써서 같은 이벤트는 덮어쓴다. 보관 7일 | 기본 설계서 [공통 기본값](02_DevSpec.md#공통-기본값) · [저장](02_DevSpec.md#저장-store) | G-01 |
| `event_id` | 문자열 · 필수. 원본 바이트에서 계산한 해시. 같은 원본이면 같은 값이다 | 이벤트 스키마 [필드](02-1_EventSchema.md#필드-evt-fields) · 토픽 명세 [raw 토픽](02-2_Topics.md#raw-토픽) | G-01 |
| 탐지 규칙 테이블 | 칸 이름 여덟(팀 결정 D-01): `id` · `name` · `engine` · `source_types` · `condition` · `on_missing` · `priority` · `group_by`. 칸의 타입은 미정(G-06 담당). 탐지 작업이 읽기만 한다 | 스토리 명세 [PostgreSQL 테이블 넷의 스키마 (WBS 3.1.3 · 12/14~12/16)](#postgresql-테이블-넷의-스키마-wbs-313--12141216) · 기본 설계서 [PostgreSQL에 두는 것](02_DevSpec.md#postgresql에-두는-것) · [PostgreSQL에서 읽기만 하는 것](02_DevSpec.md#postgresql에서-읽기만-하는-것) | G-01 |
| 자산 · GeoIP 테이블 | 자산: 관제 대상 자원의 이름과 중요도. 중요도는 글자 값이다(`asset_criticality`가 string). GeoIP: GeoLite2 국가 CSV를 넣고 출발지 주소가 든 대역으로 국가를 찾는다. 둘 다 NiFi 정규화가 읽기만 한다 | 스토리 명세 [PostgreSQL 테이블 넷의 스키마 (WBS 3.1.3 · 12/14~12/16)](#postgresql-테이블-넷의-스키마-wbs-313--12141216) · 이벤트 스키마 [필드](02-1_EventSchema.md#필드-evt-fields) · 기본 설계서 [테이블 넷 — 탐지 규칙 · 자산 · GeoIP · 차단 IP 목록](02_DevSpec.md#테이블-넷--탐지-규칙--자산--geoip--차단-ip-목록) | G-01 |
| 차단 IP 목록 테이블 | 자동 해제 뒤에도 행은 남기고 끝나는 시각으로 가린다. NiFi 정규화가 읽는다. 테이블 넷 모두 PostgreSQL에 두고 지우지 않으며 매일의 백업 · 복원에 들어간다 | 스토리 명세 [PostgreSQL 테이블 넷의 스키마 (WBS 3.1.3 · 12/14~12/16)](#postgresql-테이블-넷의-스키마-wbs-313--12141216) · 기본 설계서 [PostgreSQL에 두는 것](02_DevSpec.md#postgresql에-두는-것) · [테이블 넷 — 탐지 규칙 · 자산 · GeoIP · 차단 IP 목록](02_DevSpec.md#테이블-넷--탐지-규칙--자산--geoip--차단-ip-목록) | G-01 |

## 이 기능이 하는 일
**스토리.** 개발자는 저장소를 받아 컴포즈를 한 번 올리면, 견본 한 건이 수집 엔드포인트에서 검색 화면까지 가는 것을 본다.

| 항목 | 내용 |
|---|---|
| 범위 | 로컬 컴포즈로 전 구간을 가장 얇게 잇는다(아래 "범위의 세부") |
| 범위 밖 | 클라우드 배포 · 탐지 · 알림 · 가입과 로그인(G-02) · 알림 테이블(G-07) · 테이블의 초기 데이터(탐지 규칙 G-06 · GeoIP와 자산 G-04) · 데이터 보강(G-04) |
| 먼저 있어야 하는 것 | 없음 |
| 지켜야 하는 정의 | [따르는 정의의 내용](#따르는-정의의-내용)의 두 표(용어 · 지켜야 하는 정의)에 내용을 그대로 적었다 |

**범위의 세부.**

- 구성요소와 버전은 클라우드와 같고 복제 수만 1이다.
- Kafka 4.3.2(KRaft · 주키퍼 없음)와 NiFi 2.13.0을 쓴다.
- 견본은 cloudtrail 한 건이다. 수집 엔드포인트로 raw 토픽 `logs.raw.trail`에 넣는다(Kafka 프로듀서 · 로컬은 자체 서명 인증서).
- NiFi의 흐름은 정규화와 적재 둘이다. 정규화는 Redis를 데이터 보강의 캐시로 쓴다(보강 자체는 G-04).
- AWS(CloudWatch Logs · S3)가 필요한 부분은 LocalStack 4.14.0으로 흉내 낸다.
- 게이트웨이와 인증 서비스를 컴포즈에 올린다. 가입 · 로그인 기능은 G-02가 채운다.
- 로컬에는 로드밸런서와 Ingress가 없다. 게이트웨이와 Kafka 바깥 리스너에 바로 붙는다.
- PostgreSQL 테이블 넷(탐지 규칙 · 자산 · GeoIP · 차단 IP 목록)의 스키마를 만든다(WBS 3.1.3).
- 토픽 일곱을 만든다. raw 토픽 셋과 DLQ 둘(정규화 전 · 정규화 후)이 들어 있다(RQ-32 · ADR-118).

### 닫는 조건에 더하는 것 (팀 결정 D-09)
- 팀원 전원이 로컬 컴포즈를 한 번씩 직접 올려, 견본 한 건이 검색 화면에 보이는 것을 확인한다.
- 확인한 사람의 이름을 백로그의 증거 칸에 적는다.
- 사람이 한 번 하는 확인이라 테스트 행으로 세지 않는다.
- 통합 담당은 따로 두지 않는다. 주마다의 통합은 같이 한다(`docs/PROCESS.md` [한 주의 리듬](../PROCESS.md#한-주의-리듬)).

### 이 컴포즈로 다시 돌려 볼 것
아래 넷은 검증용 컴포즈(`verify_v024/`)로 이미 확인했다. 이 스토리의 컴포즈로 한 번 더 돌린다.

- 결과는 정하지 못한 것이나 [결정과 이유](#결정과-이유)에 적는다.
- 뒤 스토리들이 이 결과에 기대므로 R2를 열기 전에 끝낸다.
- 한 번 돌려 확인하는 것이라 테스트 행으로 세지 않는다.

| 다시 돌려 볼 것 | 검증용 컴포즈의 결과 |
|---|---|
| Kafka 4.3.2 · NiFi 2.13.0 · Elasticsearch 7.10.0-oss · Spark 3.5.1 · Redis 6.2.14 · PostgreSQL 10.13이 함께 뜨고 서로 붙는다 | 확인(`37_로컬_재검증_결과.md` 1절) |
| 보내는 쪽이 Kafka 바깥 리스너(TLS)로 raw 토픽에 직접 넣고 `acks=all`의 확인을 받는다 | 확인(`37_로컬_재검증_결과.md` 2절) |
| NiFi 정규화가 raw 토픽 셋을 읽고, 읽은 토픽으로 로그 소스를 정한다. 다른 로그 소스의 본문은 정규화 전 DLQ로 보낸다 | 확인(`38_v0.26_변경기록_1206.md` 3절) |
| 토픽 자동 생성을 끈 상태에서 기동 절차가 토픽을 만든다(`02-2_Topics.md`) | 확인(`37_로컬_재검증_결과.md` 2절 · `38_v0.26_변경기록_1206.md` 3절 — DLQ 하나 · 토픽 여섯인 구성으로 돌렸다) |

토픽에 대해 더 정해진 것:

- 두 DLQ 토픽의 이름은 미정이다. 이 스토리 담당이 정해 `02-2_Topics.md`에 적는다(정하지 못한 것).
- 클라우드에서 토픽 일곱을 같은 이름으로 만드는 것은 G-03의 범위다.

### 컴포즈의 Kafka 설정 둘
`apache/kafka` 이미지로 띄울 때 걸린 것이다(`37_로컬_재검증_결과.md` 1절).

| 설정 | 지킬 것 | 지키지 않으면 |
|---|---|---|
| 리스너 이름 | 바깥 리스너의 이름을 `SSL`로 둔다. 다른 이름(예: `EXTERNAL`)을 쓰려면 `KAFKA_SSL_KEYSTORE_LOCATION`과 암호를 직접 준다 | 브로커가 키스토어 없이 떠서 TLS 연결이 모두 실패한다 |
| 데이터 볼륨 | `KAFKA_LOG_DIRS`를 볼륨을 붙인 경로로 준다 | 컨테이너를 다시 만들 때 토픽과 메시지가 사라진다 |

리스너 이름의 이유: 이 이미지는 알림 주소에 `SSL://`이 있을 때만 `KAFKA_SSL_KEYSTORE_FILENAME`과 암호 파일을 브로커 설정으로 바꿔 준다.

### PostgreSQL 테이블 넷의 스키마 (WBS 3.1.3 · 12/14~12/16)
- 이 스토리가 탐지 규칙 · 자산 · GeoIP · 차단 IP 목록 테이블의 스키마를 만든다.
- 스키마 태스크는 WBS 3.1.3대로 황인찬 · 손인선 · 원종현이 맡는다.
- 알림 테이블은 이 스토리가 만들지 않는다. G-07이 정의하고 만든다(WBS 4.3.1 · R2).
- 매일의 백업 · 복원에 넷 모두 들어간다(G-10).
- 넷이 만들어지는지는 `test_ops_compose_creates_tables_and_auth_service`가 본다.
- 칸은 그 칸을 쓰는 스토리의 담당이 정한다. 정해지기 전에는 R1에서 테이블을 먼저 만들고, 정해지면 맞춘다.

| 테이블 | 정해진 것 | 미정 — 정하는 사람 | 읽는 쪽 · 쓰는 쪽 |
|---|---|---|---|
| 탐지 규칙 | 칸 이름 여덟(팀 결정 D-01): `id` · `name` · `engine` · `source_types` · `condition` · `on_missing` · `priority` · `group_by`. 뜻과 값은 `G-06_DetectEngine.md` [이 기능이 하는 일](G-06_DetectEngine.md#이-기능이-하는-일) | 칸의 타입 — G-06 담당 | 탐지 작업이 읽는다(G-06) |
| 자산 | 관제 대상 자원(서버 · 계정 등)의 이름과 중요도를 담는다(RQ-7). 중요도는 글자 값이다(ADR-108 — Elasticsearch의 `asset_criticality`가 keyword). 값은 초기 데이터로 넣고 등록 화면은 없다 | 중요도 값의 종류 · 칸 이름 · 칸 타입 — G-04 담당(ADR-102) | NiFi 정규화가 읽는다(G-04). 초기 데이터는 G-04가 넣는다 |
| GeoIP | GeoLite2 국가 CSV를 넣고, 출발지 주소가 든 대역으로 국가를 찾는다(RQ-7) | 칸 · 색인 — G-04 담당. CSV를 받는 곳 · 갱신 주기 · 넣는 작업은 G-04 정하지 못한 것 | NiFi 정규화가 읽는다(G-04) |
| 차단 IP 목록 | 자동 해제 뒤에도 행은 남기고 끝나는 시각으로 가린다(G-31 · G-10) | 칸 — G-31 담당. 필수 범위에서 누가 채우는지는 G-13 정하지 못한 것 | NiFi 정규화가 읽는다(G-04 · G-13). 대응이 쓴다(G-31 — 고도화) |

### 정해진 값
인수조건이 가리키는 이름이다. 재지 않은 값이라 만들면서 바꿀 수 있다. 바꾸면 팀에 알린다.

| 이름 | 값 |
|---|---|
| `skeleton_visible_seconds` | 60(견본을 보낸 뒤 검색 화면에 보이기까지의 상한. G-03의 뼈대 행도 이 이름을 쓴다) |

## 엔드포인트
해당 없음 — 엔드포인트가 없는 스토리다.

## 규칙
<!-- 담당이 채운다. 언제 되고 언제 안 되는가. 지켜야 하는 정의를 대괄호 두 겹으로 가리키며 적는다. 숫자에는 이름을 붙인다(이름 하나에 값 하나). -->
### PostgreSQL 스키마 — 초기화 파일과 차례
- PostgreSQL의 테이블 전부와 서비스마다의 DB 계정을 이 절에서 정한다. 2026-12-11 팀이 G-07 담당에게 맡겼다.
- 이 절의 결정과 이유는 공통 결정 기록(`../adr/00_공통_결정기록.md`) ADR-138 ~ ADR-144다.
- 파일은 저장소의 `data/postgres-init/`에 둔다. PostgreSQL 컨테이너는 볼륨이 비어 있을 때 이 폴더의 파일을 이름 차례로 한 번 돌린다.
- `.sql` 파일은 `ON_ERROR_STOP`으로 돈다. 파일 하나가 실패하면 컨테이너가 멈춘다.
- `.sh` 파일에는 실행 권한을 준다(`git update-index --chmod=+x`). 실행 권한이 없으면 entrypoint가 source로 읽는다. 그러면 파일 안의 `exit`가 초기화 전체를 끝낸다.
- 비밀번호를 받는 파일만 `.sh`다. 비밀번호는 `.env.secrets`의 환경 변수로 받는다(G-02 ADR 19와 같은 방식).

| 파일 | 만드는 것 | 칸을 정한 곳 | 고치는 스토리 |
|---|---|---|---|
| `01_detect_rules.sql` | 탐지 규칙 `detect_rules` · 수정 시각 트리거 | G-06 결정 기록 | G-01(칸은 G-06 · G-16 · G-17 · G-25가 계획 회의에서) |
| `02_enrichment.sql` | 자산 `assets` · GeoIP `geoip` · 차단 IP 목록 `blocked_ips` | 아래 [테이블 정의](#테이블-정의) | G-01 |
| `03_auth_schema.sh` | 사용자 `users` · 사원인증키 `employee_key` · 가입 시도 `signup_attempts` · 감사 기록 `auth_audit` · 계정 `auth_service` | G-02 [테이블 정의](G-02_Login.md#테이블-정의) | G-02 · G-22 |
| `04_alerts.sql` | 알림 `alerts` · 상태 변경 이력 `alert_history`. G07a-T-001이 S1에 넣는다(10 · 06이 기댄다) | G-07 [알림 테이블 (`alerts`)](G-07_AlertFeed.md#알림-테이블-alerts) | G-07(알림 그룹핑의 열은 G-20) |
| `05_ground_truth.sql` | 검증 데이터 `ground_truth` | 아래 [테이블 정의](#테이블-정의) | G-14 |
| `06_responses.sql` | 대응 기록 `responses` · 차단 계정 목록 `blocked_accounts` | 아래 [테이블 정의](#테이블-정의) | G-31 |
| `10_service_accounts.sh` | 서비스 계정 여섯과 권한 | 아래 [서비스마다의 DB 계정](#서비스마다의-db-계정) | G-01 |
| `90_restore.sh` | 전날 덤프의 데이터를 넣는다. 덤프가 없으면 건너뛴다 | 아래 [매일의 복원과 차례](#매일의-복원과-차례) | G-10 |
| `95_seed_rules.sql` | 처음 넣을 탐지 규칙 | G-06 | G-06 · G-16 · G-17 · G-25 |
| `96_` 이후 | 자산의 초기 데이터 · GeoIP CSV 넣기 | G-04 | G-04 |

- 테이블을 만드는 파일(01 ~ 06)은 `CREATE TABLE IF NOT EXISTS` · `CREATE INDEX IF NOT EXISTS`로 쓴다. 다시 돌려도 결과가 같다.
- 열을 더할 때는 같은 파일에 `ALTER TABLE … ADD COLUMN IF NOT EXISTS`를 더한다.
- 새 테이블이 필요한 스토리는 07 ~ 09 가운데 빈 번호의 파일을 더하고 이 표에 한 줄을 더한다.

### 매일의 복원과 차례
- 순서는 테이블 → 계정 → 복원 → 처음 데이터다.
- 덤프는 데이터만 담는다(`pg_dump -Fc --data-only`). 테이블 정의와 계정은 덤프에 넣지 않는다. 매일 아침 초기화 파일이 다시 만든다.
- 복원은 `pg_restore --data-only --disable-triggers --exit-on-error`로 한다.
  - 테이블이 먼저 있어야 데이터만 담은 덤프가 들어간다. 그래서 복원(90)은 테이블 파일 뒤에 둔다.
  - 트리거를 끄지 않으면 복원한 탐지 규칙의 `updated_at`이 복원한 시각으로 바뀐다.
  - 시퀀스의 값도 덤프에 들어 있다. 복원 뒤 새 알림 번호는 전날 마지막 번호 다음부터다.
- 처음 데이터(95 이후)는 복원 뒤에 넣는다. `INSERT … ON CONFLICT DO NOTHING`이라 복원된 행은 그대로 둔다. 복원보다 먼저 넣으면 같은 키에서 복원이 멈춘다.
- 덤프를 어디서 받아 `90_restore.sh`가 읽는 자리에 두는지는 G-10이 정한다. 로컬에는 덤프가 없어 건너뛴다.
- 덤프를 테이블 파일보다 먼저 두지 않는다. 데이터만 담은 덤프가 들어갈 자리가 없다(`../adr/00_공통_결정기록.md` ADR-138).

### 테이블 정의
탐지 규칙(`01_detect_rules.sql`) — 칸과 타입은 G-06 결정 기록대로다.

```sql
CREATE TABLE IF NOT EXISTS detect_rules (
  id           text         PRIMARY KEY,                    -- 규칙 번호(R-003)
  name         text         NOT NULL,
  engine       text         NOT NULL CHECK (engine IN ('simple','threshold')),
  source_types text[]       NOT NULL,
  condition    jsonb        NOT NULL,
  on_missing   text         CHECK (on_missing IN ('skip')), -- 비우면 skip
  priority     text         NOT NULL CHECK (priority IN ('P1','P2','P3')),
  group_by     text         NOT NULL,
  description  text,
  updated_at   timestamptz  NOT NULL DEFAULT now()
);
CREATE OR REPLACE FUNCTION detect_rules_touch() RETURNS trigger AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END
$$ LANGUAGE plpgsql;
DROP TRIGGER IF EXISTS detect_rules_touch ON detect_rules;
CREATE TRIGGER detect_rules_touch BEFORE INSERT OR UPDATE ON detect_rules
  FOR EACH ROW EXECUTE PROCEDURE detect_rules_touch();
```

- `engine` · `on_missing` · `priority`의 허용 값 밖은 DB가 넣지 못하게 막는다. 그래서 형식이 틀린 규칙 행(G-16)은 `condition`이 조건 형식에 맞지 않는 행이다.
- 트리거는 지우고 다시 만든다. 그래서 다시 돌려도 결과가 같다.

자산 · GeoIP · 차단 IP 목록(`02_enrichment.sql`):

```sql
CREATE TABLE IF NOT EXISTS assets (
  host_value        text  PRIMARY KEY,   -- 이벤트의 host와 정확히 같은 값
  asset_name        text  NOT NULL,
  asset_criticality text  NOT NULL       -- 값의 종류는 G-04
);
CREATE TABLE IF NOT EXISTS geoip (
  network      cidr     PRIMARY KEY,
  country_code char(2)  NOT NULL
);
CREATE INDEX IF NOT EXISTS ix_geoip_network ON geoip USING gist (network inet_ops);
CREATE TABLE IF NOT EXISTS blocked_ips (
  id          bigserial    PRIMARY KEY,
  ip          inet         NOT NULL,
  blocked_at  timestamptz  NOT NULL DEFAULT now(),
  ends_at     timestamptz  NOT NULL,
  response_id bigint,                    -- 대응 기록 번호. 사람이 넣은 행은 비어 있다
  CHECK (ends_at > blocked_at)
);
CREATE INDEX IF NOT EXISTS ix_blocked_ips_ip_ends ON blocked_ips (ip, ends_at);
```

- 국가는 `network >>= 출발지::inet`으로 찾는다(G-04).
- 차단 중인 주소는 `ends_at > now()`인 행이다. 해제해도 행은 지우지 않는다(G-31 · G-10).
- `response_id`는 외래 키가 아니다. 대응 기록 테이블은 06에서 만들어 02보다 늦다.

사용자의 연속 실패 수(G-22) — `03_auth_schema.sh`에 더한다:

```sql
ALTER TABLE users ADD COLUMN IF NOT EXISTS fail_count   integer      NOT NULL DEFAULT 0;
ALTER TABLE users ADD COLUMN IF NOT EXISTS locked_until timestamptz;
GRANT UPDATE (fail_count, locked_until) ON users TO auth_service;
```

검증 데이터(`05_ground_truth.sql`) — 칸은 G-14 [검증 데이터 한 줄의 칸](G-14_GroundTruthLog.md#검증-데이터-한-줄의-칸)이다. API 이름은 G-14 담당이 정한다.

```sql
CREATE TABLE IF NOT EXISTS ground_truth (
  id             bigserial    PRIMARY KEY,
  started_at     timestamptz  NOT NULL,
  ended_at       timestamptz  NOT NULL,
  tool           text         NOT NULL CHECK (tool IN ('replay','gotestwaf','manual')),
  purpose        text         NOT NULL CHECK (purpose IN ('evaluation','development','demo')),
  technique      text         NOT NULL,
  target         text         NOT NULL,
  expected_rules text[]       NOT NULL CHECK (cardinality(expected_rules) >= 1),
  source_dataset text,
  written_by     text         NOT NULL,   -- 토큰의 요원(X-User-Id)
  written_at     timestamptz  NOT NULL DEFAULT now(),
  is_late        boolean      NOT NULL,   -- 지연 기록
  CHECK (started_at <= ended_at),
  CHECK (tool <> 'replay' OR source_dataset IS NOT NULL)
);
CREATE INDEX IF NOT EXISTS ix_ground_truth_range ON ground_truth (started_at, ended_at);
```

- 용도의 저장 값은 평가용 `evaluation` · 개발용 `development` · 시연용 `demo`다.
- 400을 내는 검사는 서비스가 먼저 한다. 제약은 서비스를 거치지 않고 넣은 줄을 막는다.

대응 기록 · 차단 계정 목록(`06_responses.sql`):

```sql
CREATE TABLE IF NOT EXISTS responses (
  id          bigserial    PRIMARY KEY,
  alert_id    bigint       NOT NULL REFERENCES alerts (id),
  action      text         NOT NULL,   -- block_src_ip · 계정 적기(이름은 G-31)
  target      text         NOT NULL,   -- 주소 또는 행위 계정
  status      text         NOT NULL CHECK (status IN ('EXECUTED','FAILED')),
  error       text,
  executed_by text         NOT NULL,
  executed_at timestamptz  NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS ix_responses_alert ON responses (alert_id);
CREATE TABLE IF NOT EXISTS blocked_accounts (
  id          bigserial    PRIMARY KEY,
  actor       text         NOT NULL,   -- CloudTrail 알림의 행위 계정(user)
  alert_id    bigint       NOT NULL REFERENCES alerts (id),
  response_id bigint       NOT NULL REFERENCES responses (id),
  recorded_at timestamptz  NOT NULL DEFAULT now()
);
```

- 대응 기록의 한 행은 실행 한 번이다. AWS 호출의 결과가 나온 뒤 한 번 넣고 고치지 않는다.
- 차단 계정 목록은 차단 IP 목록과 따로 둔다. 주소(`inet`)와 계정 이름은 타입이 다르다.
- `action`에는 CHECK를 두지 않는다. 계정 적기의 이름이 아직 없다(G-31). 다른 이름의 400은 알림 서비스가 낸다.

### 서비스마다의 DB 계정
- 서비스마다 계정 하나를 둔다. 계정마다 필요한 테이블과 열에만 권한을 준다.
- 관리 계정 `zerolog`(`POSTGRES_USER`)는 초기화 · 복원 · 팀원이 규칙과 자산을 직접 고칠 때만 쓴다. 서비스는 쓰지 않는다.
- `10_service_accounts.sh`는 계정이 없으면 만들고 있으면 비밀번호만 맞춘다. 비밀번호 변수가 하나라도 비어 있으면 멈춘다.
- 모든 계정에서 `public` 스키마의 CREATE를 거둔다(G-02 ADR 25와 같다).

| 계정 | 쓰는 쪽 | 비밀번호 변수 | 권한 |
|---|---|---|---|
| `auth_service` | 인증 서비스 | `AUTH_DB_PASSWORD` | G-02 [G-01과 맞춘 것](G-02_Login.md#g-01과-맞춘-것-2026-12-11-회의)의 권한 표 · 위 G-22 줄 |
| `detect_job` | 탐지 작업 | `DETECT_DB_PASSWORD` | `detect_rules` SELECT |
| `nifi_enrich` | NiFi 정규화 | `NIFI_DB_PASSWORD` | `assets` · `geoip` · `blocked_ips` SELECT |
| `alert_writer` | 알림 처리 작업 | `ALERT_WRITER_DB_PASSWORD` | `alerts` INSERT · SELECT(`id`, `detection_id`) · `alert_history` INSERT · 두 시퀀스 USAGE |
| `alert_service` | 알림 서비스 | `ALERT_DB_PASSWORD` | `alerts` SELECT · UPDATE(`status`, `assignee_id`, `verdict`, `updated_at`) · `detect_rules` SELECT(`id`, `name`) · `alert_history` · `responses` · `blocked_ips` · `blocked_accounts` SELECT · INSERT · 네 시퀀스 USAGE |
| `ml_service` | ML 서비스 | `ML_DB_PASSWORD` | `alerts` SELECT(`id`, `detection_id`) · UPDATE(`ml_probability`) |
| `report_service` | 보고·검증 서비스 | `REPORT_DB_PASSWORD` | `alerts` · `alert_history` · `detect_rules` SELECT · `ground_truth` SELECT · INSERT · 시퀀스 USAGE |

- 알림 테이블을 세 쪽이 자기 열만 고치는 것(기본 설계서 [알림 테이블에서 만난다](02_DevSpec.md#알림-테이블에서-만난다))을 열 단위 UPDATE 권한으로 막는다.
- `alert_writer`의 SELECT(`detection_id`)는 `ON CONFLICT … DO NOTHING`이 충돌을 보려고 읽는 열이다. 이 권한이 없으면 저장이 거부된다(PostgreSQL 10.13 · 17에서 확인).
- 어느 서비스 계정도 지우기(DELETE)와 상태 변경 이력 고치기(UPDATE)를 하지 못한다.
- 보고·검증 서비스는 알림과 상태 변경 이력을 이 계정으로 직접 읽는다. 알림 서비스의 API를 부르지 않는다.
- 보고·검증 서비스의 `detect_rules` 읽기는 검증 데이터의 기대하는 규칙이 있는지 보려는 것이다(G-14 [DB 계정이 닿는 테이블](G-14_GroundTruthLog.md#db-계정이-닿는-테이블)).
- 이벤트 검색 서비스와 게이트웨이에는 PostgreSQL 계정이 없다. 이벤트 검색이 알림 상태로 거르는 방법(G-08)에 PostgreSQL이 필요하면 G-08이 이 표에 한 줄을 더한다.
- 알림 그룹핑(G-20)을 넣으면 `alert_writer`에 그 열의 UPDATE를 더한다.

**PostgreSQL 17(`postgres:17-alpine` — 17.12)에서 확인한 것.** 10.13에서도 같았다. 위 파일 아홉으로 빈 컨테이너를 띄워 본 결과다(`03`은 G-02 표의 줄을 줄여 넣은 판).

- 계정마다 되는 일과 막히는 일 46가지가 표대로였다. 두 요원이 같이 확인하면 `WHERE status = 'NEW'`로 한 쪽만 바뀌는 것도 봤다.
- 01 · 02 · 04 · 05 · 06 · 95와 10을 다시 돌려도 결과가 같았다. 10을 다시 돌리면 비밀번호가 바뀌고, 비밀번호가 비면 멈췄다.
- 데이터만 담은 덤프를 빈 볼륨에 복원하면 건수 · 알림 상태 · 규칙의 `updated_at` · 다음 알림 번호가 이어졌다. 95는 복원된 규칙을 건드리지 않았다(`INSERT 0 0`).

## 예외
<!-- 담당이 채운다. [규칙](#규칙)의 "안 되는 경우" 한 줄마다 한 행. -->
| 상황 | 응답 (상태 코드 · 오류 코드) | 바뀌는 것 |
|---|---|---|

## 화면 상태
<!-- 담당이 채운다. 화면이 있으면 로딩 · 정상 · 빈 결과 · 에러 각각 무엇이 보이는가. 없으면 "해당 없음". -->

## 결정과 이유
이 스토리의 결정과 이유는 [`../adr/G-01_Skeleton.md`](../adr/G-01_Skeleton.md)에 적는다.

## 테스트
인수조건은 스토리 파일(`../stories/`)에 있다(ADR-123). 다른 문서가 이 스토리의 "[테스트](#테스트)"이라고 적은 곳은 아래 스토리 파일의 인수조건 표를 뜻한다.

- 스토리 파일의 인수조건이 전부 통과해야 그 스토리가 닫힌다.
- 담당이 [예외](#예외)에 예외를 더하면 그 예외의 행을 해당 스토리 파일에 더한다.

| 스토리 | 스토리 파일 | 인수조건 행 |
|---|---|---|
| G-01 워킹 스켈레톤 — 로그 한 건이 수집 엔드포인트에서 검색 화면까지 간다 | [`../stories/G-01.md`](../stories/G-01.md) | 2 |

행을 읽을 때 알아 둘 것:

- "검색 화면"은 R1에서는 Kibana나 Elasticsearch 조회로 본다. 관제 화면의 이벤트 검색(G-08)은 R2다.
- 무엇으로 확인하는지는 이 스토리 담당이 S1에 정해 Then에 적는다(정하지 못한 것).
- 테이블 넷은 칸 타입이 미정이라 테이블이 있는지만 본다.

## 태스크
태스크 표는 스토리 파일에 있다(ADR-123) — `../stories/G-01.md`. 태스크는 스토리 파일의 스토리 번호를 가리킨다.

## 정하지 못한 것
<!-- 기본 설계서나 공통 인터페이스 명세에 답이 없어 못 정한 것 · [이 기능이 하는 일](#이-기능이-하는-일)과 [테스트](#테스트)를 고쳐야 하는 것 · 다른 스토리와 겹치는 것. 한 줄에 하나. 없으면 "없음". -->
- **출발점 컴포즈** — 로컬 검증에 쓴 컴포즈를 출발점으로 쓸지 담당이 정한다. `verify/`는 수신 흐름(ListenHTTP)을 빼고 Kafka를 4.3.2로 올려야 한다. 그렇게 고친 판이 `verify_v024/`다(`37_로컬_재검증_결과.md`).
- **R1의 "검색 화면"** — Kibana로 볼지 Elasticsearch 조회로 볼지 이 스토리 담당이 S1에 정한다. G-03의 뼈대 행도 여기서 정한 것을 따른다.
- **NiFi 화면** — 들어가는 길(포트 포워딩 · 내부 Ingress)과 로그인 방식이 미정이다. NiFi 2.x 화면은 기본이 HTTPS와 로그인이다.
- **NiFi 흐름의 저장 위치** — 흐름은 Flow Registry(Git)로 버전을 관리한다. 저장소 안의 위치가 미정이다. 로컬 검증은 흐름을 REST API 스크립트로 다시 만들었다.
- **테이블 넷의 칸** — 탐지 규칙의 칸 타입은 G-06 담당, 자산과 GeoIP의 칸은 G-04 담당, 차단 IP 목록의 칸은 G-31 담당이 정한다([PostgreSQL 테이블 넷의 스키마 (WBS 3.1.3 · 12/14~12/16)](#postgresql-테이블-넷의-스키마-wbs-313--12141216)). 서비스마다 닿는 테이블과 DB 계정은 이 스토리 담당이 정한다.
  알림 테이블은 G-07이 `db/init/20_alerts.sql`에 따로 둔다. 테이블 넷의 파일을 같은 `db/init/` 폴더에 둘지와 파일 차례는 G-07 담당과 12/16까지 정한다.
- **DLQ 토픽 둘의 이름** — 이 스토리 담당이 정한다(토픽을 처음 만드는 스토리다 · ADR-118). 정하면 `02-2_Topics.md`에 적고 G-03이 같은 이름으로 클라우드에 만든다. 그 전까지 다른 스토리는 "정규화 전 DLQ(이름 미정)" · "정규화 후 DLQ(이름 미정)"로 적는다.
- **팀원 PC의 메모리** — 전 구간이 한 번에 안 뜨는 사람이 있으면 팀 결정 D-09의 "전원이 한 번씩"을 어떻게 채울지 계획 회의에서 정한다(로컬 검증에서 NiFi 최대 1.5GiB · 탐지 엔진 약 806MiB).

아래는 이미 정해진 것이다. 정하지 못한 것이 아니라 알아 둘 것이다.

- 첫 로컬 검증은 Kafka 4.2.2 + NiFi 2.13.0 + Elasticsearch 7.10.0-oss 조합으로 마쳤다. 본 구간은 정규화 → 정규화 토픽(실패는 DLQ) · Elasticsearch 적재 · Spark가 정규화 토픽 읽기다. 그때의 HTTPS 묶음 수신 구간은 지금 구조에 없다.
- NiFi의 실측 메모리와 저장소 크기는 `G-03_CloudSkeleton.md`에 있다.
