# G-03 Terraform 다시 짠 것 (2026-12-28)

기준은 기본 설계서(`02_DevSpec`)와 시스템 아키텍처 v7이다. 명세에 없어서 정한 것은 2026-12-28 팀장 결정을 따랐다.
기존 `feature/G-03-onks-eks`의 `Z-Login/On-ks/terraform`을 바탕으로 했고, 살릴 수 있는 것은 그대로 두었다.

로컬에서 `terraform validate`까지 통과했다. `plan`과 `apply`는 아직 돌리지 않았다.

## 파일

| 파일 | 내용 |
|---|---|
| `providers.tf` · `backend.tf` | 기존과 같다. state 버킷과 키도 같다. `random` provider는 쓰지 않아 뺐다 |
| `variables.tf` | 대역 · 가용 영역 · 노드 유형. K3s 시절 변수(`admin_cidr` · `key_pair_name` · `k3s_token`)는 지웠다 |
| `vpc.tf` | 관제 시스템 VPC 10.0.0.0/16. 서브넷 넷, 라우팅 테이블 둘 |
| `nat.tf` | NAT 인스턴스 t4g.nano (퍼블릭 d) |
| `eks.tf` | EKS 1.35, 스팟 그룹 3대, 온디맨드 그룹 0대, EBS CSI 애드온, VPC CNI 애드온(네트워크 정책 켬) |
| `target_agent_iam.tf` | 관제 대상 EC2의 수집 에이전트 권한: 로그 그룹 둘 `FilterLogEvents`만, S3는 체크포인트 파일 하나만(기본은 없음) |
| `modules.tf` · `modules/` | G-12 Juice Shop ALB + WAF, G-04a CloudTrail을 그대로 가져다 붙임 |
| `iam_node.tf` | 노드 역할과 권한(LB 컨트롤러 · EBS · S3 추가) |
| `target_vpc.tf` | 관제 대상 VPC 10.1.0.0/16, 퍼블릭 a · d |
| `target_ec2.tf` | 관제 대상 EC2 t3.small과 Juice Shop 컨테이너 |
| `outputs.tf` | 클러스터 정보와 G-12 target-waf에 넘길 값 |
| `policies/lbc-iam-policy-v3.6.3.json` | LB 컨트롤러 공식 IAM 정책(컨트롤러 저장소 v3.6.3) |

## 서브넷

| VPC | 서브넷 | CIDR | 두는 것 |
|---|---|---|---|
| 관제 10.0.0.0/16 | 퍼블릭 a | 10.0.0.0/24 | 화면 ALB 다리 |
| | 퍼블릭 d | 10.0.1.0/24 | NAT 인스턴스 · 수집 NLB · 화면 ALB |
| | 프라이빗 a | 10.0.10.0/24 | EKS ENI 전용 |
| | 프라이빗 d | 10.0.11.0/24 | 노드 · 파드 (공인 IP 없음) |
| 관제 대상 10.1.0.0/16 | 퍼블릭 a | 10.1.0.0/24 | Juice Shop ALB |
| | 퍼블릭 d | 10.1.1.0/24 | 관제 대상 EC2 · Juice Shop ALB |

퍼블릭 서브넷에는 `kubernetes.io/role/elb = 1`, 프라이빗 서브넷에는 `kubernetes.io/role/internal-elb = 1` 태그가 있다. LB 컨트롤러가 이 태그를 보고 로드밸런서를 둘 서브넷을 고른다.

## 기존 코드와 달라진 것

| 항목 | 기존 | 지금 |
|---|---|---|
| 관제 VPC 대역 | 10.30.0.0/16 | 10.0.0.0/16 |
| 서브넷 | 퍼블릭 a · c · d만 | 퍼블릭 a · d, 프라이빗 a · d |
| 노드 위치 | 퍼블릭(공인 IP 있음) | 프라이빗 d(공인 IP 없음) |
| 나가는 길 | 인터넷 게이트웨이 직접 | NAT 인스턴스 |
| 클러스터 서브넷 | 퍼블릭 셋 | 프라이빗 d · a |
| 스팟 노드 | 1대 (r6i · r5) | 3대 (r6i · r5 · r8i-flex) |
| 온디맨드 그룹 | 없음 | 기본 0대, 손으로 올린 대수는 apply가 되돌리지 않음 |
| 노드 역할 권한 | EBS만 | EBS · LB 컨트롤러 · S3는 백업 버킷 `ml/` 읽기만(12/29) |
| 관제 대상 VPC | 없음 (기본 VPC나 EKS VPC에 섞임) | 10.1.0.0/16 따로 |
| 관제 대상 EC2 접속 | SSH 22 + 키 | SSM만 (SSH 닫음) |

그대로 둔 것: 클러스터 역할, Launch Template의 IMDSv2 hop limit 2, EBS CSI 애드온, EKS API 공개 주소(전체 공개).

## NAT 인스턴스가 하는 일

- `source_dest_check = false`: 자기 주소가 아닌 트래픽을 대신 내보내려면 꺼야 한다.
- 부팅 스크립트에서 IP 포워딩을 켜고, VPC(10.0.0.0/16)에서 온 트래픽을 iptables MASQUERADE로 자기 주소로 바꿔 내보낸다.
- 프라이빗 라우팅 테이블의 기본 경로(0.0.0.0/0)가 이 인스턴스를 가리킨다.
- t4g는 ARM이라 Amazon Linux 2023 arm64 이미지를 쓴다.
- 접속은 SSM으로만 한다. 노드 그룹은 NAT 경로가 생긴 뒤에 만들어진다.

## 실행 순서 (매일 아침)

처음 한 번: `cp terraform.tfvars.example terraform.tfvars`로 팀 공인 IP(`team_cidrs`)를 넣는다. 팀 IP는 저장소에 올리지 않는다(2026-12-29). 이 파일이 없으면 `plan`이 값을 묻는다.

```bash
terraform init
terraform plan -out=tfplan      # 무엇이 생기는지 먼저 본다
terraform apply tfplan

../../k8s/scripts/up.sh         # kubeconfig 연결 · LB 컨트롤러(3.6.3) 설치부터 클러스터 안 전부
```

G-12 target-waf에는 이 폴더의 출력값을 넘긴다. 변수 이름을 맞춰 두었다.

```hcl
target_vpc_id            = "<terraform output -raw target_vpc_id>"
target_public_subnet_ids = <terraform output -json target_public_subnet_ids>
target_ec2_id            = "<terraform output -raw target_ec2_id>"
allowed_alb_cidrs        = ["<팀 IP>/32", "<target_ec2_public_ip>/32"]
```

저녁 종료는 `../../k8s/scripts/down.sh`가 한다(기존 `teardown_eks.sh` 순서). Ingress와 LB 서비스를 먼저 지우고 `terraform destroy`를 돌린다.

## apply 전에 확인할 것

- **r8i-flex.xlarge가 서울 ap-northeast-2d에 있는지** 확인해야 한다. 없으면 노드 그룹 생성이 실패하니 `spot_instance_types`에서 뺀다.
  ```bash
  aws ec2 describe-instance-type-offerings --location-type availability-zone \
    --filters Name=location,Values=ap-northeast-2d --region ap-northeast-2 \
    --query "InstanceTypeOfferings[].InstanceType" | grep -E "r6i.xlarge|r5.xlarge|r8i-flex.xlarge"
  ```
- 같은 state 키를 쓰므로, 옛 구성이 남아 있으면 첫 apply가 옛 VPC(10.30)를 지우고 새로 만든다. 옛 클러스터에 LB 컨트롤러가 만든 ALB나 NLB가 남아 있으면 VPC 삭제가 막히니 먼저 지운다.

## 아직 안 한 것

| 할 일 | 담당 스토리 |
|---|---|
| ~~Kafka 3대 + 바깥 리스너 TLS + 수집 NLB 매니페스트~~ → `../../k8s`에 작성, 로컬 시험 통과 | G-03 T-002 |
| ~~화면 Ingress HTTPS~~ → 인증서는 `../persistent`, Ingress는 `../../k8s/app/40-ingress.yaml` | G-03 T-003 |
| ~~수집 에이전트 역할의 권한~~ → `target_agent_iam.tf` | G-03 (명세 180행) |
| ~~NetworkPolicy가 실제로 막게 하기~~ → `eks.tf`의 vpc-cni `enableNetworkPolicy` | G-03 (명세 315행) |
| ~~이미지 저장소~~ → `../persistent/ecr.tf` (상시, 9개) | G-11 |
| `zoose-target` 삭제, `bootstrap.sh`의 VPC 넘기는 부분을 위 출력값으로 교체 | G-12 · G-03 |
| 위협 모델에 감수한 위험 기록: 모든 파드가 노드 역할(LB 컨트롤러 · EBS CSI 권한)을 같이 씀, EKS API 전체 공개, NAT 한 대 | G-03 |
