#!/usr/bin/env bash
set -euo pipefail

REGION="${AWS_REGION:-ap-northeast-2}"
TS=$(date +%Y%m%d_%H%M%S)
OUT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../backups" && pwd)"
mkdir -p "$OUT_DIR"
REPORT_MD="${OUT_DIR}/audit_soc_zoose_${TS}.md"

{
  echo "# [Login-Local] SOC · Zoose 유휴 리소스 감사 (${TS})"
  echo "- **리전:** ${REGION}"
  echo ""
  echo "## 1. 네트워크 고정 과금 리소스 (ALB · NAT · EIP)"
  echo '```text'
  aws elbv2 describe-load-balancers --region "$REGION" \
    --query 'LoadBalancers[?contains(LoadBalancerName,`zerolog`) || contains(LoadBalancerName,`zoose`)].[LoadBalancerName,State.Code,DNSName]' --output table
  aws ec2 describe-nat-gateways --region "$REGION" --filter Name=state,Values=available,pending \
    --query 'NatGateways[].[NatGatewayId,State,VpcId]' --output table
  aws ec2 describe-addresses --region "$REGION" \
    --query 'Addresses[].[PublicIp,AllocationId,AssociationId]' --output table
  echo '```'

  echo "## 2. 컴퓨팅 · 스토리지 (EC2 · ASG · EBS)"
  echo '```text'
  aws ec2 describe-instances --region "$REGION" --filters Name=instance-state-name,Values=running,stopped \
    --query 'Reservations[].Instances[?contains(Tags[?Key==`Name`]|[0].Value,`zerolog`) || contains(Tags[?Key==`Name`]|[0].Value,`zoose`)].[InstanceId,InstanceType,State.Name,Tags[?Key==`Name`]|[0].Value]' --output table
  aws autoscaling describe-auto-scaling-groups --region "$REGION" \
    --query 'AutoScalingGroups[?contains(AutoScalingGroupName,`zerolog`)].[AutoScalingGroupName,DesiredCapacity]' --output table
  aws ec2 describe-volumes --region "$REGION" --filters Name=status,Values=available \
    --query 'Volumes[].[VolumeId,Size,VolumeType]' --output table
  echo '```'

  echo "## 3. 보안 · 로그 · S3 (WAFv2 · CloudWatch · S3)"
  echo '```text'
  aws wafv2 list-web-acls --scope REGIONAL --region "$REGION" \
    --query 'WebACLs[?Name==`zerolog-soc-web-acl` || Name==`Login-acl`].[Name,Id]' --output table
  aws logs describe-log-groups --region "$REGION" \
    --query 'logGroups[?contains(logGroupName,`zerolog`) || contains(logGroupName,`zoose`)].[logGroupName,retentionInDays,storedBytes]' --output table
  aws s3api list-buckets \
    --query 'Buckets[?contains(Name,`zerolog`) || contains(Name,`zoose`)].[Name,CreationDate]' --output table
  echo '```'

  echo "## 4. 로컬 modern-nifi 컨테이너 상태 (과금 없음)"
  echo '```text'
  nerdctl ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}" 2>/dev/null || true
  echo '```'
} | tee "$REPORT_MD"

echo "[OK] 감사 리포트 저장: ${REPORT_MD}"
