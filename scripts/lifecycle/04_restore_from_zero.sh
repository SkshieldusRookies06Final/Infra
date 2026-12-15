#!/usr/bin/env bash
set -euo pipefail

REGION="${AWS_REGION:-ap-northeast-2}"
INFRA_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MY_IP=$(curl -s ifconfig.me)

echo "=== [1/3] 관제사(aws-k3s-soc) 프로바이더 초기화 및 기동 ==="
SOC_TF="${INFRA_ROOT}/terraform/aws-k3s-soc"
if [ ! -f "${SOC_TF}/terraform.tfvars" ]; then
  cat << TFVARS > "${SOC_TF}/terraform.tfvars"
admin_cidr    = "${MY_IP}/32"
k3s_token     = "zerolog-k3s-soc-token-2026"
key_pair_name = "zerolog-soc-key"
TFVARS
fi

terraform -chdir="$SOC_TF" init -upgrade
terraform -chdir="$SOC_TF" apply -auto-approve

SOC_TG=$(aws elbv2 describe-target-groups --region "$REGION" --names zerolog-soc-tg --query 'TargetGroups[0].TargetGroupArn' --output text)
SOC_ID=$(aws elbv2 describe-target-health --region "$REGION" --target-group-arn "$SOC_TG" --query 'TargetHealthDescriptions[0].Target.Id' --output text)
SOC_IP=$(aws ec2 describe-instances --region "$REGION" --instance-ids "$SOC_ID" --query 'Reservations[0].Instances[0].PublicIpAddress' --output text)
SOC_SG=$(aws ec2 describe-instances --region "$REGION" --instance-ids "$SOC_ID" --query 'Reservations[0].Instances[0].SecurityGroups[0].GroupId' --output text)
echo "[OK] 관제사 기동 완료: SOC_ID=${SOC_ID} | SOC_IP=${SOC_IP} | SOC_SG=${SOC_SG}"

echo -e "\n=== [2/3] 관제 대상(zoose-target) 프로바이더 초기화 및 기동 ==="
ZOOSE_TF="${INFRA_ROOT}/terraform/zoose-target"
cat << TFVARS > "${ZOOSE_TF}/terraform.tfvars"
admin_cidr                 = "${MY_IP}/32"
aws_k3s_soc_collector_host = "${SOC_IP}"
aws_k3s_soc_collector_port = 8889
TFVARS

terraform -chdir="$ZOOSE_TF" init -upgrade
terraform -chdir="$ZOOSE_TF" apply -auto-approve

ZOOSE_IP=$(terraform -chdir="$ZOOSE_TF" output -raw zoose_ec2_public_ip)
ZOOSE_URL=$(terraform -chdir="$ZOOSE_TF" output -raw zoose_alb_url)

echo -e "\n=== [3/3] 관제사 보안 그룹(8889/tcp) 허용 및 ALB Healthy 대기 ==="
aws ec2 authorize-security-group-ingress --region "$REGION" \
  --group-id "$SOC_SG" --protocol tcp --port 8889 --cidr "${ZOOSE_IP}/32" 2>/dev/null || true

ZOOSE_TG=$(aws elbv2 describe-target-groups --region "$REGION" --names zoose-target-tg --query 'TargetGroups[0].TargetGroupArn' --output text)
aws elbv2 wait target-in-service --region "$REGION" --target-group-arn "$ZOOSE_TG"

echo "[OK] 전체 복구 완료!"
echo " - 관제사(SOC) IP : ${SOC_IP}"
echo " - 관제 대상 URL  : ${ZOOSE_URL} (IP: ${ZOOSE_IP})"
