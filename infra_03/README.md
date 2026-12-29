# 인프라 배포 묶음 (2026-12-28)

ZeroLog 관제 시스템의 AWS 인프라와 클러스터 안 배포를 한 폴더에 모은 것이다.
아직 저장소에 올리지 않았다. AWS에서도 돌리지 않았다. 검사는 모두 로컬에서 했다.
기준은 최신 명세(02_DevSpec · G-03 · G-10 · G-11 · 02-2_Topics), 아키텍처 v7, DFD v7이다.

## 구성

```
인프라_배포/
├─ terraform/
│  ├─ daily/        매일 apply · destroy — VPC 둘, NAT, EKS, 관제 대상 EC2, WAF, CloudTrail
│  └─ persistent/   한 번만 apply — 화면 인증서(ACM), 이미지 저장소(ECR 9개)
└─ k8s/             클러스터 안 — 카프카 · 데이터 · NiFi · 탐지 · 앱 · Ingress · 정책 · 스크립트
```

| 폴더 | 자세한 설명 |
|---|---|
| `terraform/daily` | [terraform/daily/README.md](terraform/daily/README.md) |
| `terraform/persistent` | `main.tf`(인증서) · `ecr.tf` 머리말 |
| `k8s` | [k8s/README.md](k8s/README.md) · [k8s/kafka/README.md](k8s/kafka/README.md) · [k8s/data/postgres-init/README.md](k8s/data/postgres-init/README.md) |

## 실행 순서

이 폴더를 연 위치에서 그대로 쓴다. 스크립트는 `terraform/daily`를 기본값으로 스스로 찾는다.

**처음 한 번**

```bash
terraform/persistent/scripts/make_ui_cert.sh <드라이브>/ui-cert
KAFKA_KEYSTORE_PASSWORD='12자 이상' k8s/scripts/make_kafka_certs.sh <드라이브>/kafka-certs
terraform -chdir=terraform/persistent init
terraform -chdir=terraform/persistent apply -var ui_cert_dir=<드라이브>/ui-cert
cp k8s/secrets.env.example k8s/secrets.env      # 값 채우기 (UI_CERT_ARN · ECR 은 위 출력)
cp terraform/daily/terraform.tfvars.example terraform/daily/terraform.tfvars   # 팀 공인 IP(team_cidrs). 올라가지 않는다
PUSH=1 ECR=<ecr_registry> k8s/images/build_images.sh
```

**매일 아침 (09:30)**

```bash
terraform -chdir=terraform/daily init      # 처음 한 번
terraform -chdir=terraform/daily apply
k8s/scripts/up.sh
```

**매일 저녁 (17:20)**

```bash
BACKUP_SCRIPT=<G-10 백업 스크립트> k8s/scripts/down.sh
```

## 저장소에 두지 않는 것

`.gitignore`에 넣었다. 팀 드라이브에만 보관한다.

- `k8s/secrets.env`: DB 암호, JWT, 사원 키, NiFi 암호
- 인증서와 키: `*.p12`, `*.pem`, `*.key`, `keystore-password.txt`
- 만들어지는 것: `k8s/images/images.env`, `k8s/out/`, `.terraform/`

## 아직 남은 인프라 일

| 할 일 | 비고 |
|---|---|
| 실제 AWS에서 첫 기동 | ALB · NLB 생성, NetworkPolicy 막힘 두 가지, ECR 받기, r8i-flex 2d 가용 확인. 첫 apply는 옛 VPC(10.30)를 바꾼다 |
| Redmine 매니페스트 | 관제 EKS에 같이 올리고 LB는 없다(12/17 · 12/23 결정) |
| G-10 백업 스크립트를 새 구성에 맞추기 | `down.sh`의 `BACKUP_SCRIPT`로 넘긴다 |
| G-11 자동 배포(OIDC 역할 · 파이프라인) | 그때까지 `build_images.sh`를 쓴다 |
| 정리 | `zoose-target` 삭제, `bootstrap.sh`가 VPC 정보를 넘기는 부분 교체, 위협 모델에 감수한 위험 기록 |

다른 파트에 넘길 일은 [k8s/README.md](k8s/README.md)의 마지막 표에 있다.
