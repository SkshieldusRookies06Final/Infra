\# ZeroLog 하이브리드 SOC 인프라 재현 가이드 (Runbook)



`SkshieldusRookies06Final/Infra` 저장소만으로 \*\*메인 SOC 클러스터(K3s + Redmine)\*\*와 \*\*관제 대상(Zoose: Juice Shop + 2중 WAF)\*\*을 구축하고, \*\*AWS WAF · CloudTrail · Fluent.gzip\*\* 로그 파이프라인 검증 및 \*\*GoTestWaf PDF 리포트\*\*를 생성하는 표준 실행 순서입니다.



\---



\## 전체 실행 흐름 요약



| 단계 | 작업 내용 | 사용 경로 (`Infra/` 기준) | 완료 확인 기준 |

| :--- | :--- | :--- | :--- |

| \*\*Step 0\*\* | 사전 준비 | 로컬 환경 (`AWS CLI`, `.pem`, `NiFi`) | 로컬 NiFi `ListenHTTP :8889` 기동 |

| \*\*Step 1\*\* | 메인 SOC 클러스터 구축 | `terraform/aws-k3s-soc` | Spot EC2(`r6i.xlarge`) 공인 IP 확보 |

| \*\*Step 2\*\* | 관제 대상 `Zoose` 구축 | `terraform/zoose-target` | Target ALB 상태 `healthy` |

| \*\*Step 3\*\* | Redmine 배포 및 로그 연결 | `k8s/redmine`, `scripts/aws-k3s-soc` | Redmine `HTTP 200` 및 터널·포워더 연결 |

| \*\*Step 4\*\* | 시나리오 검증 및 PDF 추출 | `scripts/zoose/` | NiFi `HTTP 200` 수신 및 `.pdf` 생성 |

| \*\*Step 5\*\* | 실습 리소스 정리 | `terraform/\*` | `Destroy complete!` 확인 (과금 중단) |



\---



\## Step 0. 사전 준비 (1분 체크)



1\. \*\*로컬 수집기 기동:\*\* 로컬 환경에서 \*\*NiFi(`ListenHTTP :8889`)\*\* 및 Kafka 파이프라인이 실행 중인지 확인합니다.

2\. \*\*필수 파일 확인:\*\* AWS CLI 자격증명(`aws sts get-caller-identity`)과 EC2 접속용 `.pem` 키 경로를 확인합니다.

3\. \*\*내 공인 IP 확인:\*\*

&#x20;  ```bash

&#x20;  curl -s ifconfig.me

&#x20;  ```



\---



\## Step 1. 메인 SOC 클러스터 기동 (`aws-k3s-soc`)



K3s Spot EC2, ALB(`zerolog-soc-alb`), CloudTrail 및 기본 WAF 로그 그룹을 생성합니다.



```bash

cd terraform/aws-k3s-soc

cp -n terraform.tfvars.example terraform.tfvars

```



`terraform.tfvars`에 본인 공인 IP와 키 이름을 입력합니다.



```hcl

admin\_cidr    = "<내\_공인\_IP>/32"

k3s\_token     = "zerolog-k3s-soc-token-2026"

key\_pair\_name = "zerolog-soc-key"

```



인프라를 배포하고 생성된 \*\*Spot EC2 인스턴스 ID · 공인 IP · 보안 그룹 ID\*\*를 변수로 저장합니다.



```bash

terraform init

terraform apply -auto-approve



TG\_ARN=$(aws elbv2 describe-target-groups --names zerolog-soc-tg --query 'TargetGroups\[0].TargetGroupArn' --output text)

SOC\_ID=$(aws elbv2 describe-target-health --target-group-arn "$TG\_ARN" --query 'TargetHealthDescriptions\[0].Target.Id' --output text)

SOC\_IP=$(aws ec2 describe-instances --instance-ids "$SOC\_ID" --query 'Reservations\[0].Instances\[0].PublicIpAddress' --output text)

SOC\_SG=$(aws ec2 describe-instances --instance-ids "$SOC\_ID" --query 'Reservations\[0].Instances\[0].SecurityGroups\[0].GroupId' --output text)



echo "SOC\_ID=$SOC\_ID | SOC\_IP=$SOC\_IP \\vert{} SOC\_SG=$SOC\_SG"

```



\---



\## Step 2. 관제 대상 `Zoose` 기동 (`t3.small` + 2중 WAF)



`AWS WAFv2(Count)` → `ModSecurity CRS(On, 403 차단)` → `Juice Shop` + `Fluent Bit(gzip)` 구성을 단독 Spot 인스턴스로 배포합니다.



```bash

cd ../zoose-target

cp -n terraform.tfvars.example terraform.tfvars

```



`terraform.tfvars`에 Step 1에서 확인한 `$SOC\_IP`를 입력합니다.



```hcl

admin\_cidr                 = "<내\_공인\_IP>/32"

aws\_k3s\_soc\_collector\_host = "<Step1\_SOC\_IP>"

aws\_k3s\_soc\_collector\_port = 8889

```



배포 후 `Zoose` EC2 공인 IP를 `aws-k3s-soc` 보안 그룹(`8889/tcp`)에 허용하고 ALB 헬스 체크 완료까지 대기합니다.



```bash

terraform init

terraform apply -auto-approve



ZOOSE\_IP=$(terraform output -raw zoose\_ec2\_public\_ip)

ZOOSE\_URL=$(terraform output -raw zoose\_alb\_url)



aws ec2 authorize-security-group-ingress \\

&#x20; --group-id "$SOC\_SG" --protocol tcp --port 8889 --cidr "${ZOOSE\_IP}/32" 2>/dev/null || true



ZOOSE\_TG=$(aws elbv2 describe-target-groups --names zoose-target-tg --query 'TargetGroups\[0].TargetGroupArn' --output text)

aws elbv2 wait target-in-service --target-group-arn "$ZOOSE\_TG"

echo "\[OK] Zoose ALB 준비 완료: $ZOOSE\_URL"

```



\---



\## Step 3. Redmine 배포 및 3대 로그 파이프라인 연결



`Infra` 루트 디렉터리로 이동한 뒤 아래 3가지를 순서대로 실행합니다.



```bash

cd ../..

PEM\_KEY="<내\_키\_경로/zerolog-soc-key.pem>"

```



\### 3-1. K3s에 Redmine 배포 및 ALB 정상 확인



```bash

(

&#x20; cat k8s/redmine/00-namespace-secret.example.yaml

&#x20; echo "---"

&#x20; awk '/^---$/{doc++} doc>0{print}' k8s/redmine/01-postgres.yaml | sed 's/storageClassName: gp3/storageClassName: local-path/g'

&#x20; echo "---"

&#x20; sed 's/storageClassName: gp3/storageClassName: local-path/g' k8s/redmine/02-redmine.yaml

) | ssh -o StrictHostKeyChecking=no -i "$PEM\_KEY" "ubuntu@${SOC\_IP}" \\

&#x20; "sudo kubectl apply -f - \&\& sudo kubectl rollout status deployment/redmine -n redmine --timeout=180s"



aws elbv2 wait target-in-service --target-group-arn "$TG\_ARN"

echo "\[OK] Redmine ALB Healthy 전환 완료"

```



\### 3-2. `Fluent.gzip` 수신용 SSH 리버스 터널 연결 (`8889`)



```bash

ssh -o StrictHostKeyChecking=no -i "$PEM\_KEY" "ubuntu@${SOC\_IP}" \\

&#x20; "sudo sed -i 's/^#\*GatewayPorts.\*/GatewayPorts clientspecified/' /etc/ssh/sshd\_config \&\& sudo systemctl restart ssh"



ssh -f -N -o StrictHostKeyChecking=no -o ServerAliveInterval=30 -i "$PEM\_KEY" \\

&#x20; -R "0.0.0.0:8889:10.4.13.136:8889" "ubuntu@${SOC\_IP}"

```



\### 3-3. CloudWatch(`WAF` · `CloudTrail`) → NiFi 포워더 실행



```bash

WAF\_LOG\_GROUP="aws-waf-logs-zoose-target" \\

&#x20; nohup python3 scripts/aws-k3s-soc/cw\_to\_nifi.py > /tmp/cw\_to\_nifi.log 2>\&1 \&

```



\---



\## Step 4. 5종 시나리오 검증 및 `GoTestWaf` PDF 리포트 추출



1\. \*\*정상 · 이상탐지 · SQLi · LFI · 스캐너 5종 검증:\*\*

&#x20;  ```bash

&#x20;  bash scripts/zoose/verify\_5\_scenarios.sh "$ZOOSE\_URL"

&#x20;  tail -n 15 /tmp/cw\_to\_nifi.log

&#x20;  ```

&#x20;  \* \*\*확인 기준:\*\* 정상 요청 `HTTP 200`, 공격 요청 `HTTP 403` 응답 및 `/tmp/cw\_to\_nifi.log` 내 `\[waf]` · `\[cloudtrail]` → `NiFi HTTP 200` 출력



2\. \*\*GoTestWaf 전체 스캔 및 PDF 리포트 생성:\*\*

&#x20;  ```bash

&#x20;  bash scripts/zoose/run-gotestwaf.sh "$ZOOSE\_URL" ./gotestwaf-reports

&#x20;  ls -lh ./gotestwaf-reports/\*.pdf

&#x20;  ```



\---



\## Step 5. 실습 종료 및 AWS 비용 정리



모든 테스트와 리포트 추출이 끝나면 백그라운드 프로세스를 종료하고 클라우드 리소스를 삭제합니다.



```bash

\# 1. 로컬 포워더 및 리버스 터널 종료

pkill -f cw\_to\_nifi.py || true

pkill -f "8889:10.4.13.136:8889" || true



\# 2. AWS 리소스 전체 삭제

terraform -chdir=terraform/zoose-target destroy -auto-approve

terraform -chdir=terraform/aws-k3s-soc destroy -auto-approve

```

