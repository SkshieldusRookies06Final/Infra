# G-03 Kafka 매니페스트 (2026-12-28)

G-03 T-002(LB 컨트롤러 + NLB 브로커 1대1 TLS)의 Kafka 부분이다. 기준은 기본 설계서 · G-03 명세 · `02-2_Topics` · 시스템 아키텍처 v7이다.
TLS 설정은 로컬 검증 compose(`SOC_파일모음/verify_v024`)에서 동작을 확인한 값을 가져왔다.
Terraform(`../../terraform/daily`)으로 클러스터를 만들고 LB 컨트롤러를 설치한 다음에 쓴다.

## 파일

| 파일 | 내용 |
|---|---|
| `00-gp3-storageclass.yaml` | gp3 StorageClass (기존 G-03 파일 그대로) |
| `01-namespace.yaml` | 네임스페이스 `zerolog-data` |
| `02-collect-nlb-service.yaml` | 수집 NLB: 1대, 리스너 5140 · 5141 · 5142, 퍼블릭 d, 관제 대상 EC2 주소만 허용 |
| `03-kafka-statefulset.yaml` | 브로커 3대(KRaft), 안쪽 주소 서비스 두 개 |
| `04-create-topics-job.yaml` | 토픽 8개 (파티션 3, 복제 3, 보관 24시간) |
| `../scripts/make_kafka_certs.sh` | 브로커 인증서를 **한 번만** 만든다 |
| `../scripts/deploy_kafka.sh` | 매일 아침 순서대로 올린다 |

## 정한 것 (2026-12-28 팀장 결정)

| 항목 | 정한 것 | 이유 |
|---|---|---|
| 안쪽 리스너 | 평문 (9092) | 명세는 TLS를 바깥 리스너에만 건다. Spark 탐지 작업 코드에 보안 설정이 없다. G-03 명세의 "미정"을 닫는다 |
| NLB와 브로커 연결 | NLB 1대 + 포트 분리 | 명세대로 NLB 1대. 브로커 n은 5140+n에서만 듣고, NLB 상태 검사가 그 포트를 안 듣는 브로커를 뺀다 |
| 브로커 인증서 | 한 번 만들어 팀 드라이브에 보관 | 매일 바꾸면 보내는 쪽의 고정 인증서도 매일 바꿔야 한다 |
| 브로커 배치 | 가능하면 노드마다 한 대 | 노드가 모자라도 뜬다 |

## 리스너

| 이름 | 포트 | 보안 | 누가 붙나 | 알림 주소 |
|---|---|---|---|---|
| PLAINTEXT | 9092 | 평문 | NiFi · Spark · 알림 서비스 | `kafka-n.kafka-headless.zerolog-data.svc.cluster.local:9092` |
| CONTROLLER | 9093 | 평문 | 브로커끼리 투표 | 없음 |
| EXTERNAL | 5140 + n | SSL (상호 TLS 없음) | 수집 에이전트 · Fluent Bit · 리플레이 | `<NLB 주소>:5140+n` |

안쪽 클라이언트가 처음 붙는 주소는 `kafka.zerolog-data.svc.cluster.local:9092`다.

## 처음 한 번: 인증서 만들기

```bash
KAFKA_KEYSTORE_PASSWORD='12자 이상 암호' ../scripts/make_kafka_certs.sh ./kafka-certs
```

- 만들어지는 파일: `kafka.keystore.p12`, `kafka-ca.pem`, `keystore-password.txt`
- 유효기간은 120일이다(최종 발표 02/02까지).
- 폴더째 팀 드라이브에 올린다. **git에 올리지 않는다.**
- `kafka-ca.pem`은 보내는 쪽 담당(G-04 수집 에이전트, G-24 Fluent Bit, G-15 리플레이)에게 준다.

## 매일 아침

```bash
CERT_DIR=<드라이브의 kafka-certs> TF_DIR=../../terraform/daily ../scripts/deploy_kafka.sh
```

1. StorageClass와 네임스페이스를 만든다.
2. 인증서 시크릿 `kafka-tls`를 만든다.
3. 수집 NLB를 만든다. 허용 주소는 Terraform 출력 `target_ec2_public_ip`다.
4. NLB 주소가 나올 때까지 기다린 뒤 ConfigMap `kafka-collect-endpoint`에 넣는다.
5. 브로커 3대를 올린다. 알림 주소에 그날의 NLB 주소가 들어간다.
6. 토픽 8개를 만든다.

마지막에 보내는 쪽에 넣을 `bootstrap.servers`가 출력된다.

**보내는 쪽 설정:** `security.protocol=SSL`, `ssl.ca.location=kafka-ca.pem`. 그리고 **주소 이름 검사를 끈다**(NLB 주소가 매일 바뀌기 때문이다). librdkafka 기준으로는 `ssl.endpoint.identification.algorithm=none`이다.

## 저녁 종료

NLB 서비스를 먼저 지운다. 기존 `teardown_eks.sh`에는 옛 이름 `kafka-0-nlb`가 적혀 있으니 `kafka-collect-nlb`로 바꿔야 한다.

```bash
kubectl -n zerolog-data delete svc kafka-collect-nlb
```

## 로컬 시험 결과 (minikube, 2026-12-28)

| 확인한 것 | 결과 |
|---|---|
| 브로커 3대 기동, KRaft 투표 | 통과: 투표자 0 · 1 · 2, 리더 선출됨 |
| 알림 주소가 브로커마다 다름 | 통과: `EXTERNAL://<host>:5140` · `5141` · `5142` |
| 브로커가 자기 포트에서만 들음 (NLB 상태 검사 트릭의 전제) | 통과: kafka-n은 5140+n만 열림, 나머지 둘은 닫힘 |
| 토픽 8개, 파티션 3, 복제 3, ISR 3 | 통과 |
| 바깥 리스너 TLS 1.3, `kafka-ca.pem`만 믿는 쪽은 검증 성공 | 통과 (Verify return code 0) |
| 다른 인증서를 믿는 쪽은 실패 | 통과 (code 18) |
| 바깥 리스너에 평문으로 붙으면 거절 | 통과 |
| 안쪽 평문 9092로 브로커 3대 조회 | 통과 |

시험할 때는 메모리 요청을 줄이고, gp3 대신 minikube 저장소를 썼다.

**로컬에서 확인하지 못한 것 (클라우드에서 확인):**

- LB 컨트롤러가 NLB를 퍼블릭 d에 만들고, 보안 그룹에 허용 주소를 넣는지
- 포트마다 대상 그룹에서 브로커 하나만 정상으로 잡히는지
- 관제 대상 EC2에서 NLB를 거쳐 실제로 메시지가 들어가는지

## 알아 둘 것

- 브로커 하나가 내려가면 그 포트의 대상 그룹이 전부 비정상이 된다. 이때 NLB는 다른 브로커로 보내지만 그 브로커는 그 포트를 듣지 않아 거절한다. 보내는 쪽은 나머지 두 브로커로 이어 보내고, 복제 3 · `min.insync.replicas=2`라 쓰기는 계속된다.
- 자원 요청(CPU 500m, 메모리 2Gi, 힙 1GB)은 실측값이 아니다. 실측 뒤 고친다(G-03 [로컬 실측]).
