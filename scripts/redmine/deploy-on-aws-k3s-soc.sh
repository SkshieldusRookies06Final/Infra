#!/usr/bin/env bash
set -euo pipefail

REGION="${AWS_REGION:-ap-northeast-2}"
ALB_NAME="zerolog-soc-alb"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REDMINE_DIR="$(dirname "$SCRIPT_DIR")"
KUBECONFIG_PATH="/tmp/aws-k3s-soc.kubeconfig"
SSH_KEY_PATH="${SSH_KEY_PATH:-$HOME/.ssh/zerolog-key.pem}"

echo "=== [1/4] 선행 인프라(aws-k3s-soc) 기동 상태 확인 ==="
ALB_ARN=$(aws elbv2 describe-load-balancers --region "$REGION" --names "$ALB_NAME" \
  --query 'LoadBalancers[0].LoadBalancerArn' --output text 2>/dev/null || echo "None")
ALB_DNS=$(aws elbv2 describe-load-balancers --region "$REGION" --names "$ALB_NAME" \
  --query 'LoadBalancers[0].DNSName' --output text 2>/dev/null || echo "None")

if [ "$ALB_ARN" = "None" ] || [ -z "$ALB_ARN" ]; then
  echo "[ABORT] $ALB_NAME 이 존재하지 않습니다. Z-Login/infra/aws-k3s-soc 를 먼저 terraform apply 하세요."
  exit 1
fi

TG_ARN=$(aws elbv2 describe-target-groups --region "$REGION" --load-balancer-arn "$ALB_ARN" \
  --query 'TargetGroups[0].TargetGroupArn' --output text)
INSTANCE_ID=$(aws elbv2 describe-target-health --region "$REGION" --target-group-arn "$TG_ARN" \
  --query 'TargetHealthDescriptions[0].Target.Id' --output text)

INSTANCE_STATE=$(aws ec2 describe-instances --region "$REGION" --instance-ids "$INSTANCE_ID" \
  --query 'Reservations[0].Instances[0].State.Name' --output text)
PUBLIC_IP=$(aws ec2 describe-instances --region "$REGION" --instance-ids "$INSTANCE_ID" \
  --query 'Reservations[0].Instances[0].PublicIpAddress' --output text)
INSTANCE_TYPE=$(aws ec2 describe-instances --region "$REGION" --instance-ids "$INSTANCE_ID" \
  --query 'Reservations[0].Instances[0].InstanceType' --output text)

if [ "$INSTANCE_STATE" != "running" ]; then
  echo "[ABORT] 대상 Spot 인스턴스($INSTANCE_ID) 상태가 running 이 아닙니다: $INSTANCE_STATE"
  exit 1
fi
echo "[OK] 선행 인프라 확인 완료: $INSTANCE_ID ($INSTANCE_TYPE, IP: $PUBLIC_IP, ALB: $ALB_DNS)"

echo -e "\n=== [2/4] Spot EC2 K3s kubeconfig 추출 ==="
if [ -f "$SSH_KEY_PATH" ]; then
  ssh -o StrictHostKeyChecking=no -i "$SSH_KEY_PATH" "ubuntu@${PUBLIC_IP}" \
    "sudo cat /etc/rancher/k3s/k3s.yaml" | sed "s/127.0.0.1/${PUBLIC_IP}/g" > "$KUBECONFIG_PATH"
else
  # SSH 키가 없으면 AWS SSM RunCommand로 kubeconfig 조회
  CMD_ID=$(aws ssm send-command --region "$REGION" --instance-ids "$INSTANCE_ID" \
    --document-name "AWS-RunShellScript" \
    --parameters '{"commands":["cat /etc/rancher/k3s/k3s.yaml"]}' \
    --query 'Command.CommandId' --output text)
  aws ssm wait command-executed --region "$REGION" --command-id "$CMD_ID" --instance-id "$INSTANCE_ID"
  aws ssm get-command-invocation --region "$REGION" --command-id "$CMD_ID" --instance-id "$INSTANCE_ID" \
    --query 'StandardOutputContent' --output text | sed "s/127.0.0.1/${PUBLIC_IP}/g" > "$KUBECONFIG_PATH"
fi
chmod 600 "$KUBECONFIG_PATH"
export KUBECONFIG="$KUBECONFIG_PATH"

kubectl get nodes -o wide

echo -e "\n=== [3/4] Redmine + PostgreSQL 배포 (NodePort 30080 / local-path) ==="
cd "$REDMINE_DIR/k3s"
if [ -x "./k3s-ctl.sh" ]; then
  bash ./k3s-ctl.sh up
else
  kubectl apply -f 00-namespace-secret.example.yaml
  awk '/^---$/{doc++} doc>0{print}' 01-postgres.yaml | sed 's/storageClassName: gp3/storageClassName: local-path/g' | kubectl apply -f -
  sed 's/storageClassName: gp3/storageClassName: local-path/g' 02-redmine.yaml | kubectl apply -f -
fi

kubectl rollout status deployment/redmine -n redmine --timeout=180s || kubectl get pods -n redmine

echo -e "\n=== [4/4] ALB Target Health(30080) 및 접속 확인 ==="
aws elbv2 describe-target-health --region "$REGION" --target-group-arn "$TG_ARN" \
  --query 'TargetHealthDescriptions[].[Target.Id,Target.Port,TargetHealth.State,TargetHealth.Reason]' --output table
echo "접속 주소: http://${ALB_DNS}"
