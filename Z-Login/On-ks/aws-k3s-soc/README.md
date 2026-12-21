# ZeroLog AWS K3s Spot & CloudWatch Logs (`On-ks/aws-k3s-soc`)

AWS 서울 리전(`ap-northeast-2`)에 **외부 진입(ALB + AWS WAFv2) · 보안 로그 직결(CloudWatch Logs) · K3s Spot 클러스터**를 한 번에 띄우고, 로컬 `modern-nifi` 파이프라인과 하이브리드로 연결하는 Terraform 코드입니다.

## 1. 무엇이 되는가? (핵심 기능)
| 영역 | 구성 리소스 | 실제 동작 |
| :--- | :--- | :--- |
| **외부 접속 & WAF 방어** | `zerolog-soc-alb` + `zerolog-soc-web-acl` | 공인 HTTP(`:80`) 진입점을 열고 SQLi · 일반 웹 공격을 `403 Forbidden`으로 즉시 차단하며, SOAR IPSet(`zerolog-soc-soar-blocklist`) 동적 차단을 지원합니다. |
| **보안 로그 직결 수집** | `aws-waf-logs-zerolog-soc`<br>`/aws/cloudtrail/zerolog-soc` | 별도 S3 · SQS 큐 없이 AWS WAFv2 차단 로그와 CloudTrail 감사 이벤트를 CloudWatch Logs(보존 14일)로 직접 적재합니다. |
| **저비용 K3s Spot 노드** | `zerolog-soc-k3s-spot-asg` (`min=1, max=2`) | Ubuntu 24.04 + `r6i`/`r6a`/`r5` Spot 인스턴스에 K3s를 자동 설치하고 `NodePort 30080`으로 워크로드를 노출합니다. |
| **로컬 NiFi 하이브리드 연동** | `scripts/cw_to_nifi.py` | CloudWatch Logs 이벤트를 커서 기반으로 읽어 로컬 `nifi-collector:8889/contentListener` -> Kafka(`logs.normalized`)로 실시간 전달합니다. |

## 2. 딱 처음 시작하기 (Quick Start)

### Step 1. 사전 준비 (최초 1회)
- AWS 자격증명(`aws configure`, 리전 `ap-northeast-2`) 및 EC2 KeyPair(`zerolog-soc-key`) 준비
- 상세 CLI 설치(`awscli`, `terraform`, `kubectl`)는 `docs/01-setup-and-runbook.md` 참고

### Step 2. AWS 인프라 배포 (`apply`)
```bash
cd "/mnt/c/Users/user/Desktop/최-프/인프라/제로로그/Login-Local/Z-Login/On-ks/aws-k3s-soc"
MY_IP="$(curl -s https://checkip.amazonaws.com)/32"

terraform init
terraform apply -auto-approve \
  -var="admin_cidr=${MY_IP}" \
  -var="key_pair_name=zerolog-soc-key" \
  -var="k3s_token=zerolog_k3s_spot_cluster_secret_2026"
```

### Step 3. 현재 IP · ALB · WAF · CloudWatch 상태 한 번에 확인
```bash
./scripts/search_aws_net.sh
```

### Step 4. 로컬 `modern-nifi`와 실시간 로그 연동 (선택)
```bash
nohup python3 ./scripts/cw_to_nifi.py > /tmp/cw_to_nifi.log 2>&1 &
tail -f /tmp/cw_to_nifi.log
```

### Step 5. 실습 종료 후 전체 리소스 삭제 (`destroy`)
```bash
pkill -f cw_to_nifi.py 2>/dev/null || true
MY_IP="$(curl -s https://checkip.amazonaws.com)/32"

terraform destroy -auto-approve \
  -var="admin_cidr=${MY_IP}" \
  -var="key_pair_name=zerolog-soc-key" \
  -var="k3s_token=zerolog_k3s_spot_cluster_secret_2026"
```

## 3. 문서 및 디렉터리 안내
- `docs/01-setup-and-runbook.md`: 도구 설치, `kubeconfig` 추출, K3s 워크로드 배포 및 파기 절차
- `docs/02-architecture-and-spec.md`: 보안 그룹 포트 정책, WAFv2 룰셋 스펙, 검증 명령어
- `docs/03-execution-history.md`: 배포 검증 결과 및 트러블슈팅 이력
- `scripts/search_aws_net.sh`: 공인 IP, WSL2 `eth0`, 로컬 NiFi IP, AWS VPC/EC2/ALB/CloudWatch 일괄 조회
- `scripts/cw_to_nifi.py`: CloudWatch Logs -> 로컬 NiFi `8889` 포워더
- `k8s/zerolog-k3s-stack.yaml`: K3s `zerolog` 네임스페이스, CloudWatch ConfigMap, Frontend(`NodePort 30080`) 매니페스트
