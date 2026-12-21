# 01. 설치 · 배포 · 운영 런북 (WSL Ubuntu 24.04)

## 1. 사전 필수 CLI 설치 (`awscli`, `terraform`, `kubectl`)
```bash
sudo apt-get update -y
sudo apt-get install -y awscli curl jq unzip gnupg software-properties-common

# HashiCorp Terraform 공식 저장소 등록 및 설치
curl -fsSL https://apt.releases.hashicorp.com/gpg | sudo gpg --dearmor --yes -o /usr/share/keyrings/hashicorp-archive-keyring.gpg
echo "deb [signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] https://apt.releases.hashicorp.com $(lsb_release -cs) main" | sudo tee /etc/apt/sources.list.d/hashicorp.list
sudo apt-get update -y && sudo apt-get install -y terraform

# kubectl 설치
KUBECTL_VER=$(curl -fsSL https://dl.k8s.io/release/stable.txt)
curl -fsSL "https://dl.k8s.io/release/${KUBECTL_VER}/bin/linux/amd64/kubectl" -o /tmp/kubectl
sudo install -o root -g root -m 0755 /tmp/kubectl /usr/local/bin/kubectl && rm -f /tmp/kubectl
```

## 2. AWS 자격증명 및 SSH KeyPair 생성
```bash
aws configure
# Default region: ap-northeast-2, Default output: json

mkdir -p ~/.ssh ~/.kube
aws ec2 create-key-pair --region ap-northeast-2 --key-name zerolog-soc-key \
  --query "KeyMaterial" --output text > ~/.ssh/zerolog-soc-key.pem
chmod 600 ~/.ssh/zerolog-soc-key.pem
```

## 3. Terraform 인프라 배포 (`apply`)
```bash
cd "/mnt/c/Users/user/Desktop/최-프/인프라/제로로그/Login-Local/Z-Login/On-ks/aws-k3s-soc"
MY_IP="$(curl -s https://checkip.amazonaws.com)/32"

terraform init
terraform validate
terraform apply -auto-approve \
  -var="admin_cidr=${MY_IP}" \
  -var="key_pair_name=zerolog-soc-key" \
  -var="k3s_token=zerolog_k3s_spot_cluster_secret_2026"
```

## 4. K3s `kubeconfig` 추출 및 워크로드 배포
```bash
SERVER_PUB_IP=$(aws ec2 describe-instances --region ap-northeast-2 \
  --filters "Name=tag:Project,Values=zerolog-soc" "Name=instance-state-name,Values=running" \
  --query "Reservations[0].Instances[0].PublicIpAddress" --output text)

ssh -o StrictHostKeyChecking=no -i ~/.ssh/zerolog-soc-key.pem ubuntu@"${SERVER_PUB_IP}" \
  "until [ -f /etc/rancher/k3s/k3s.yaml ]; do echo 'waiting for k3s...' >&2; sleep 5; done; sudo cat /etc/rancher/k3s/k3s.yaml" \
  | sed "s/127.0.0.1/${SERVER_PUB_IP}/g" > ~/.kube/zerolog-k3s.yaml

export KUBECONFIG=~/.kube/zerolog-k3s.yaml
kubectl apply -f https://github.com/aws/aws-node-termination-handler/releases/download/v1.22.0/all-resources.yaml
kubectl apply -f k8s/zerolog-k3s-stack.yaml
kubectl rollout status deployment/zerolog-frontend -n zerolog
```

## 5. 실습 종료 후 전체 리소스 정리 (`destroy`)
```bash
pkill -f cw_to_nifi.py 2>/dev/null || true
MY_IP="$(curl -s https://checkip.amazonaws.com)/32"

terraform destroy -auto-approve \
  -var="admin_cidr=${MY_IP}" \
  -var="key_pair_name=zerolog-soc-key" \
  -var="k3s_token=zerolog_k3s_spot_cluster_secret_2026"
```
