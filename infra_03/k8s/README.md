# 클러스터 안 배포 묶음 (G-03 · 2026-12-28)

`../terraform/daily`로 클러스터를 만든 다음, 클러스터 안의 것을 모두 이 폴더에서 올린다.
기준은 최신 명세(02_DevSpec · G-03 · G-11 · 02-2_Topics), 아키텍처 v7, DFD v7이다.

**AWS에는 아무것도 돌리지 않았다.** 아래 "시험한 것"은 모두 로컬(Docker · minikube · 오프라인 검사)에서 한 것이다.

## 폴더

| 폴더 | 내용 |
|---|---|
| `kafka/` | 브로커 3대 · 수집 NLB · 토픽 8개. 따로 [kafka/README.md](kafka/README.md) |
| `data/` | PostgreSQL(초기화 스크립트 고친 것 포함) · Elasticsearch 3대 · Redis · 데이터 계층 NetworkPolicy |
| `nifi/` | NiFi 이미지(드라이버 추가) · NiFi 1대 · 흐름 올리기 Job · 흐름 파일 사본 · ES 색인 틀 |
| `spark/` | 탐지 작업 이미지(fat jar 설정) · Deployment(기본 0개) |
| `app/` | 게이트웨이 · 화면 · 인증 · 검색 · 알림 · ML · 자리만 둔 것 둘 · Ingress · 앱 NetworkPolicy |
| `images/` | 이미지 빌드 스크립트(브랜치 표) |
| `scripts/` | `up.sh`(아침) · `down.sh`(저녁) · `install_lbc.sh` · `deploy_kafka.sh` · `make_kafka_certs.sh` |
| `secrets.env.example` | 비밀 값과 그날 값 양식. 복사본 `secrets.env`는 저장소에 올리지 않는다(`.gitignore`) |

## 처음 한 번 (상시 자원)

```bash
# 1. 화면 인증서와 카프카 인증서 만들기 → 팀 드라이브에 보관
../terraform/persistent/scripts/make_ui_cert.sh <드라이브>/ui-cert
KAFKA_KEYSTORE_PASSWORD='12자 이상' scripts/make_kafka_certs.sh <드라이브>/kafka-certs

# 2. 상시 Terraform: ACM 인증서 + ECR 9개
terraform -chdir=../terraform/persistent init
terraform -chdir=../terraform/persistent apply -var ui_cert_dir=<드라이브>/ui-cert
#    출력 ui_certificate_arn · ecr_registry 를 secrets.env 의 UI_CERT_ARN · ECR 에 넣는다

# 3. 이미지 빌드 · 올리기 (담당자가 돌린다)
PUSH=1 ECR=<ecr_registry> images/build_images.sh      # → images/images.env 에 태그가 적힌다
```

## 매일 아침

```bash
terraform -chdir=../terraform/daily apply
scripts/up.sh
```

`up.sh`가 하는 순서: kubeconfig → LB 컨트롤러 → 네임스페이스 → 시크릿 → PostgreSQL · ES · Redis → 카프카 → NiFi(색인 틀 · 흐름 올리기) → 탐지 작업 → 데이터 정책 → 앱 → 앱 정책 · Ingress. 끝나면 관제 화면 주소가 찍힌다.
중간에 멈추면 `FROM=<단계 번호>`로 그 단계부터 다시 돌린다. `RENDER_ONLY=1`은 클러스터에 손대지 않고 채운 매니페스트만 `out/`에 쓴다.

## 저녁

```bash
BACKUP_SCRIPT=<G-10 백업 스크립트> scripts/down.sh
```

백업 → Ingress · LB 서비스 삭제 → LB가 사라질 때까지 대기 → 상태 저장 파드와 볼륨 삭제 → `terraform destroy` → 남은 과금 자원 확인.

## 정한 것

| 항목 | 정한 것 | 근거 |
|---|---|---|
| Ingress | `/api` → 게이트웨이, 나머지 → 화면. HTTPS 443(80은 돌림), 팀 주소만 | TH-17 "Ingress에는 게이트웨이와 화면만" |
| 서비스 사이 접근 | 인증 · 검색 · 알림 · 보고는 게이트웨이에서만, ML은 알림에서만, 데이터 계층은 앱 계층(`tier=app`)과 자기 네임스페이스에서만 | G-03 표 "서비스 사이 접근" · 223~224행 |
| 정책 엔진 | VPC CNI 네트워크 정책 기능(추가 노드 자원 없음). 상태 검사는 노드 IP라 정책과 상관없이 허용된다 | G-03 315행 |
| S3 권한 | 노드 역할은 백업 버킷 `ml/` 아래 `GetObject`만. tfstate와 다른 버킷은 못 만진다 | 2026-12-29 팀장 결정 · G-10 TH-14 |
| 감수한 위험 | 모든 파드가 노드 역할(LB 컨트롤러 · EBS CSI)을 같이 씀 · EKS API 전체 공개 · NAT 한 대 · Kafka 안쪽 평문. 위협 모델에 남긴다 | 2026-12-28 · 12/29 팀장 결정. 자세히는 `../인프라_배포_안내.html` "감수한 위험" |
| 이미지 태그 | `git-<짧은 sha>`, ECR은 덮어쓰기 금지 | G-11 ADR-161 |
| ML 모델 파일 | 시작 전에 S3에서 받는다. `MODEL_S3_URI`가 비면 ML 0개 | 모델 전달은 G36-T-005 협의 중 |
| NiFi 흐름 | 매일 REST로 올린다. 덮어쓰는 파라미터는 카프카 주소와 DB 암호뿐(나머지 기본값이 같은 네임스페이스 이름이라 맞는다) | 예전 `nifi-ctl.sh` 순서 |
| 탐지 작업 | Spark `local[*]` 파드 1개, 체크포인트는 gp3 볼륨. 지금은 0개 | 규칙 시드가 없으면 시작하자마자 멈춘다(아래) |
| 아직 못 띄우는 것 | 보고 서비스(코드 없음) · 알림 처리 작업(커밋 전)은 0개 | 팀장 결정 |

## 시험한 것 (로컬, 2026-12-28)

- **매니페스트 45개 스키마 검사**(kubeconform, 엄격 모드): 오류 0개. `up.sh RENDER_ONLY=1`로 채운 결과도 포함했고, 못 채운 자리표시도 0개였다.
- **NiFi 2.13.0 + 드라이버 이미지**: 빌드했고 jar 체크섬도 맞았다. `load_flows.py`로 정규화 · 적재 흐름을 올렸다. 컨트롤러 서비스는 6개와 4개가 켜졌고, 처리기는 9개와 4개가 RUNNING이었다(invalid 0개). 두 번 돌려도 결과가 같았다.
- **탐지 작업 이미지**: G-06b 코드로 fat jar 빌드가 성공했다. jar 안에 탐지 클래스, Kafka 소스, PostgreSQL 드라이버, re2j가 있다. 실제로 띄워 보니 Spark가 뜨고 설정을 출력한 뒤, 로컬에 DB가 없어 `detect_rules_db_unreachable`로 멈췄다. 이 동작이 맞다.
- **PostgreSQL 초기화**: [data/postgres-init/README.md](data/postgres-init/README.md) 참고. 계정별 17개 확인을 모두 통과했다.
- **카프카**: [kafka/README.md](kafka/README.md) 참고. minikube에서 브로커 3대, TLS, 포트 분리를 확인했다.
- **스크립트**: 전부 `bash -n`을 통과했다. `build_images.sh`는 `DRY_RUN=1`로 브랜치 표와 태그를 확인했다.
- **Terraform**: 두 폴더(`terraform/daily` · `terraform/persistent`) 모두 `validate`를 통과했다(백엔드 없이).

## Redmine (up.sh 12단계 · down.sh 0단계, 2026-12-29)

- `up.sh` 12단계가 `Redmine_AWS_전달/scripts/redmine/redmine.sh up --yes`를 부른다. S3(`s3://zerolog-backup-ap-northeast-2/redmine/latest.txt`)의 최근 백업을 넣는다. 자동 백업 CronJob은 켜지 않는다. CronJob은 IRSA 역할이 필요해서 노드 역할 클러스터에서는 쓸 수 없다.
- **HTTPS ALB를 붙인다(2026-12-29 팀장 결정 — 12/23 "LB 없음"을 바꿈).** 팀원이 각자 접속하게 하려고 화면과 같은 인증서(`UI_CERT_ARN`)와 팀 주소(`TEAM_CIDRS`)로 `redmine-ingress`를 만든다. 12단계 끝에 주소를 찍는다. 주소는 매일 바뀌고, 저녁 `down.sh`가 ingress를 지울 때 ALB도 지워진다. 끄려면 `REDMINE_LB=0`(port-forward로만 본다).
- `down.sh` 0단계가 G-10 백업보다 먼저 `redmine.sh down --yes`를 부른다. 덤프와 첨부를 S3에 올리고 `latest.txt`를 바꾼 뒤 네임스페이스를 지운다. 실패하면 멈추고, `SKIP_BACKUP=1`과 상관없이 돈다.
- S3 명령은 운영자 PC의 자격 증명으로 돈다. 노드 역할의 S3 권한(`ml/` 읽기만)과 부딪치지 않는다.
- 처음 한 번은 S3에 백업이 없다. `REDMINE_FROM=<백업 폴더> ./up.sh`로 넣는다. `redmine.sh up --from=`이 런북(`redmine` 저장소 `docs/eks-runbook.md` 5번)의 `mid_*` 형식도 받는다.
- 끄는 법: `REDMINE=0`. 위치를 바꾸려면 `REDMINE_DIR`.

로컬 minikube에서 시험했다. `aws`는 S3를 로컬 폴더로 흉내 내는 가짜 명령으로 바꿨다.

| 확인 | 결과 |
|---|---|
| `up --from=mid_20261223_1421_T004` | 286\|9\|0\|153\|1346 그대로 들어감, 로그인 화면 200 |
| `down` → `up`(S3에서) | 같은 건수로 되살아남 |
| `up.sh FROM=12`, `down.sh` 0단계 | 위와 같음. `down.sh`는 2단계(가짜 `aws`가 거부)에서 멈추게 해 두었다 |
| S3 올리기 실패 | `down.sh`가 멈추고 Redmine은 남음 |

## 시험한 것 — 전체 기동 (로컬 minikube, 2026-12-29)

`up.sh`를 3단계부터 11단계까지 그대로 돌렸다. 한 노드 minikube(11GB, 네트워크 Calico)에서 따로 만든 kubeconfig로만 했다. 1 · 2단계(kubeconfig 연결 · LB 컨트롤러)는 AWS라서 뺐다.

로컬에 맞춰 시험용 사본에서만 바꾼 것:
- StorageClass `gp3`를 minikube hostpath로 바꿨다.
- 메모리를 줄였다. 원래 요청은 약 26GiB인데 PC의 Docker 한도가 16GB다.
- NLB · ALB 주소는 가짜 이름(`nlb.local.test` · `alb.local.test`)을 상태에 넣었다.
- `aws` · `terraform`은 막은 가짜 명령으로 바꿨다.

| 확인 | 결과 |
|---|---|
| 이미지 8개를 브랜치 표대로 빌드 | 성공 |
| 11단계 끝까지 | 성공. 파드는 모두 Running이고, 토픽 · 흐름 올리기 Job은 Completed |
| ES 3대 | green, 노드 3, 색인 틀 `events` |
| 견본 CloudTrail 한 건 | `logs.raw.trail` → NiFi 정규화(PostgreSQL 보강 포함) → `logs.normalized` → ES `events-2026.12.29`(한국 날짜). DLQ 0건 |
| 게이트웨이 | 화면 200, 가입 201, 로그인 200, `/api/auth/me` 200, 토큰 없이 `/api/events` 401 |
| 검색 | 404. 게이트웨이를 거쳐 검색 서비스까지는 간다. 그 브랜치의 검색 서비스에 아직 API가 없다(뼈대) |
| NetworkPolicy (Calico가 집행) | 앱 계층: 라벨 없는 파드 → auth · search · alert · gateway · web은 막힘, `app=gateway` 파드 → auth · search · alert · web은 200. 데이터 계층: 앱 계층 → PG · Kafka 9092 · Redis · ES 9200은 연결됨, `default` 네임스페이스 → 모두 막힘, 앱 계층 → NiFi 8443 · Kafka 5140 · ES 9300은 막힘 |
| 정책을 건 뒤 다시 | 견본 한 건이 ES까지 가고, 가입 · 로그인도 그대로 된다 |
| 알림 처리 작업(G-07a 로컬 코드로 만든 이미지) | 파티션 3개를 받았다. 새 알림 한 건을 `alert_service`로 저장했다(`NEW` + 이력 1행). 잘못된 `detection_id`는 DLQ로 갔다. ML 파드가 0개라 확률 요청은 Warn만 남기고 빈칸 |

**시험하다 고친 것:** 앱 계층 파드에 `enableServiceLinks: false`를 넣었다. 같은 네임스페이스에 `alert` 서비스가 있으면 쿠버네티스가 모든 파드에 `ALERT_PORT=tcp://…`를 넣는다. 알림 처리 작업은 `server.port`를 `ALERT_PORT`로 읽어서 기동하다 멈췄다. 알림 서비스는 매니페스트에 `ALERT_PORT`를 직접 적어서 괜찮았다.

**시험하지 못한 것:**
- 실제 EKS에서 LB 컨트롤러가 ALB · NLB를 만드는지.
- VPC CNI가 정책을 Calico와 같게 집행하는지. 특히 ALB 서브넷(10.0.0.0/23)에서 게이트웨이로 들어오는 길.
- ECR 받기, 스팟 노드 3대 배치, 원래 메모리 크기.
- ML 파드(모델 없음), 탐지 작업(규칙 시드 없음).

첫 기동 때 G-03 표의 막힘 확인 두 줄(게이트웨이 아닌 파드에서 8080 호출, 알림 아닌 파드에서 ML 호출)을 꼭 다시 돌려 본다.

## 첫 AWS 기동 (2026-12-29)

팀장이 `인프라_배포`로 처음 AWS에 올렸다. 로컬 minikube에서는 디스크를 누구나 쓸 수 있고 메모리도 넉넉해서 보이지 않던 문제 넷이 나왔고, 모두 이 폴더에서 고쳤다.

| 증상 | 원인 | 고친 곳 | 다시 확인 |
|---|---|---|---|
| 노드 그룹이 20분 넘게 생성 중 → `NodeCreationFailure` | NAT 인스턴스(t4g.nano, 0.5GB)가 `dnf install`에서 메모리가 모자라 죽어 iptables가 안 깔림 → 노드가 밖으로 못 나감 | `terraform/daily/nat.tf` user_data 맨 앞에 스왑 1GB. 그날은 `scripts/nat_fix_commands.json`을 SSM으로 돌린 뒤 다시 apply | 다음 apply |
| ES 3대 `CrashLoopBackOff` — `AccessDeniedException: /usr/share/elasticsearch/data/nodes` | 새 EBS 볼륨은 root 소유인데 `fsGroup`이 EBS CSI에서 적용되지 않았다 | ES · Kafka · NiFi에 시작 전 컨테이너(busybox)로 `chown -R 1000:1000` | ES · Kafka · NiFi 모두 그날 기동됨 |
| Juice Shop ALB 502 — 컨테이너 `Restarting (1)`, `EACCES /juice-shop/logs/access.log` | 이미지가 uid 65532로 도는데 `/var/log/juice-shop`이 root 소유 | `terraform/daily/target_ec2.tf` user_data에 `chown 65532:65532`. 그날은 SSM으로 같은 명령 | 다음 apply |
| 팀원이 Redmine에 못 들어감 | 로드밸런서 없음(12/23 결정) | `up.sh` 12단계가 ALB를 붙인다(위 Redmine 절) | 다음 기동 |

그날 확인한 것: 노드 3대 Ready, 죽은 파드 없음, 토픽 8개(+ `__consumer_offsets`), 콘솔 ALB 200, Redmine ALB 200, Juice Shop 200, WAF 로그에 `SQLi_QUERYARGUMENTS` · `CrossSiteScripting_QUERYARGUMENTS` · `Log4JRCE_HEADER`가 Count로 남고 응답은 403 없음, G-04 담당이 에이전트 설치와 수집을 확인했다.

첫 apply 전에 할 일이었던 것: 같은 state 키를 쓰는 옛 인프라 코드의 자원(20개)을 그 코드로 먼저 `destroy`했다. VPC가 `k8s-elb-…` 보안 그룹 하나에 걸려 멈춰서 그것을 지우고 다시 했다.

알아 둘 것:
- Kafka는 `zerolog-data` 네임스페이스에 있다(`zerolog-kafka` 아님).
- Git Bash에서 `kubectl exec … -- /opt/...`처럼 `/`로 시작하는 경로를 넘기면 `MSYS_NO_PATHCONV=1`을 앞에 붙인다.
- 같은 날 `target_ec2.tf` · `nat.tf`의 user_data를 바꾸고 apply하면 그 EC2를 새로 만든다. 관제 대상 EC2가 바뀌면 공인 IP가 바뀌어 NLB 허용 주소가 어긋나므로 `FROM=6 up.sh`를 다시 돌린다.
- 탐지 규칙 테이블(`detect.detect_rules`)은 비어 있다. 규칙 시드는 G-06 · G-16 · G-17 · G-25 스토리에서 나오면 `data/postgres-init/`에 더한다.

## 다른 파트에 넘길 일

인프라 쪽 막힘은 풀었다. 아래는 각 파트의 코드가 와야 화면까지 이어진다.

| 할 일 | 누구 | 왜 막히나 |
|---|---|---|
| 게이트웨이에 `/api/alerts/**` 경로 추가 | 백엔드(G-08a 게이트웨이) | 지금 경로는 auth · events · web뿐이라 화면에서 알림을 못 부른다 |
| 알림 서비스 G-07d · G-07e 합치기 | 백엔드(G-07) | 빌드 표는 일단 G-07e를 쓴다 |
| 알림 처리 작업(G-07a · G-07b) 커밋 | 백엔드(G-07a · b) | 코드는 backend stash에 있다. 매니페스트는 그 코드의 환경 변수에 맞췄다. 커밋 → 그 브랜치로 알림 이미지 빌드 → `ALERT_WRITER_REPLICAS=1` |
| 보고 서비스 · 검색 API | 백엔드(G-27/28 · G-08) | 검색은 뼈대만 있다 |
| 탐지 규칙 시드(`95_seed_rules.sql`) · 자산/GeoIP 시드 | 탐지(G-16/G-17) · 수집(G-04c) | 규칙이 없으면 탐지 작업이 시작하자마자 멈춘다 → 그래서 0개로 두었다 |
| ML 모델 파일을 S3에 두기 | ML(G-36, G36-T-005) | 경로만 정하면 `MODEL_S3_URI`로 받는다 |
| 보내는 쪽 TLS 설정(`kafka-ca.pem`, 주소 이름 검사 끔) | 수집(G-04 · G-13) | NLB 주소가 매일 바뀐다 |
| `teardown_eks.sh`의 옛 이름 `kafka-0-nlb` | 인프라 | 지금은 `down.sh`가 모든 LB 서비스를 지운다 |
| GitHub Actions OIDC 역할 · 자동 배포 | 인프라(G-11) | 그때까지는 `build_images.sh`가 다리 역할을 한다 |
