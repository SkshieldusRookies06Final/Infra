#!/usr/bin/env bash
set -euo pipefail

REGION="${AWS_REGION:-ap-northeast-2}"
PROJECT="${PROJECT_NAME:-zerolog-soc}"

echo "=== [1] 로컬 & WSL2 네트워크 정보 ==="
PUBLIC_IP=$(curl -s --max-time 3 https://checkip.amazonaws.com || echo "N/A")
ETH0_IP=$(ip -4 -br addr show eth0 2>/dev/null | awk '{print $3}' | cut -d'/' -f1 || echo "N/A")
NIFI_IP=$(nerdctl inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}' nifi-collector 2>/dev/null | awk '{print $1}' || echo "N/A")
echo "Admin Public IP (admin_cidr) : ${PUBLIC_IP}/32"
echo "WSL2 eth0 IP                 : ${ETH0_IP}"
echo "Local nifi-collector IP      : ${NIFI_IP} (ListenHTTP: http://${NIFI_IP}:8889/contentListener)"

echo ""
echo "=== [2] AWS 계정 및 VPC · 서브넷 ==="
aws sts get-caller-identity --output table
aws ec2 describe-vpcs --region "${REGION}" \
  --query "Vpcs[].{VpcId:VpcId,IsDefault:IsDefault,Cidr:CidrBlock}" --output table
aws ec2 describe-subnets --region "${REGION}" \
  --filters "Name=default-for-az,Values=true" \
  --query "Subnets[].{SubnetId:SubnetId,AZ:AvailabilityZone,Cidr:CidrBlock}" --output table

echo ""
echo "=== [3] K3s Spot EC2 인스턴스 현황 ==="
aws ec2 describe-instances --region "${REGION}" \
  --filters "Name=tag:Project,Values=${PROJECT}" "Name=instance-state-name,Values=pending,running" \
  --query "Reservations[].Instances[].{InstanceId:InstanceId,Type:InstanceType,Lifecycle:InstanceLifecycle,State:State.Name,PublicIP:PublicIpAddress,PrivateIP:PrivateIpAddress}" \
  --output table

echo ""
echo "=== [4] ALB · WAFv2 · CloudWatch Logs 현황 ==="
aws elbv2 describe-load-balancers --region "${REGION}" --names "${PROJECT}-alb" \
  --query "LoadBalancers[].{Name:LoadBalancerName,DNS:DNSName,State:State.Code}" --output table 2>/dev/null || echo "ALB 미생성 상태"

TG_ARN=$(aws elbv2 describe-target-groups --region "${REGION}" --names "${PROJECT}-tg" \
  --query "TargetGroups[0].TargetGroupArn" --output text 2>/dev/null || echo "")
if [ -n "${TG_ARN}" ] && [ "${TG_ARN}" != "None" ]; then
  aws elbv2 describe-target-health --region "${REGION}" --target-group-arn "${TG_ARN}" \
    --query "TargetHealthDescriptions[].{Target:Target.Id,Port:Target.Port,State:TargetHealth.State}" --output table
fi

aws wafv2 list-web-acls --scope REGIONAL --region "${REGION}" --output table
aws logs describe-log-groups --region "${REGION}" \
  --query "logGroups[?contains(logGroupName, 'zerolog')].{LogGroup:logGroupName,RetentionDays:retentionInDays,StoredBytes:storedBytes}" \
  --output table
