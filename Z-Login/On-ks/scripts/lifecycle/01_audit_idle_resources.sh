#!/usr/bin/env bash
set -euo pipefail

REGION="${AWS_REGION:-ap-northeast-2}"
TS=$(date +%Y%m%d_%H%M%S)
OUT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../backups" && pwd)"
REPORT_MD="${OUT_DIR}/audit_${TS}.md"

START_DATE=$(date -d "7 days ago" +%Y-%m-%d)
END_DATE=$(date +%Y-%m-%d)

{
  echo "# AWS 유휴 리소스 및 일별 과금 감사 리포트 (${TS})"
  echo "- **대상 계정:** $(aws sts get-caller-identity --query 'Account' --output text)"
  echo "- **기준 리전:** ${REGION} | **조회 기간:** ${START_DATE} ~${END_DATE}"
  echo ""

  echo "## 1. 최근 7일 서비스·사용유형별 실청구 비용 (Cost Explorer)"
  echo '```text'
  aws ce get-cost-and-usage \
    --region us-east-1 \
    --time-period Start="${START_DATE}",End="${END_DATE}" \
    --granularity DAILY \
    --metrics "UnblendedCost" \
    --group-by Type=DIMENSION,Key=SERVICE Type=DIMENSION,Key=USAGE_TYPE \
    --query 'ResultsByTime[-2:].[TimePeriod.Start, Groups[?Metrics.UnblendedCost.Amount>`0.001`].[Keys[0], Keys[1], Metrics.UnblendedCost.Amount]]' \
    --output text || echo "Cost Explorer 조회 권한 또는 데이터 지연"
  echo '```'

  echo "## 2. 상시 고정 과금 네트워크 리소스 (ALB/NLB · NAT · EIP · VPC Endpoint)"
  echo '```text'
  echo "[Load Balancers]"
  aws elbv2 describe-load-balancers --region "$REGION" \
    --query 'LoadBalancers[].[LoadBalancerName,Type,State.Code,DNSName]' --output table
  echo "[NAT Gateways]"
  aws ec2 describe-nat-gateways --region "$REGION" --filter Name=state,Values=available,pending \
    --query 'NatGateways[].[NatGatewayId,State,VpcId]' --output table
  echo "[Elastic IPs]"
  aws ec2 describe-addresses --region "$REGION" \
    --query 'Addresses[].[PublicIp,AllocationId,InstanceId,AssociationId]' --output table
  echo "[VPC Interface Endpoints]"
  aws ec2 describe-vpc-endpoints --region "$REGION" \
    --query 'VpcEndpoints[].[VpcEndpointId,VpcEndpointType,ServiceName,State]' --output table
  echo '```'

  echo "## 3. 컴퓨팅 및 스토리지 잔존 내역 (EC2 · EKS · EBS · Snapshot)"
  echo '```text'
  echo "[Running/Stopped EC2]"
  aws ec2 describe-instances --region "$REGION" --filters Name=instance-state-name,Values=running,stopped \
    --query 'Reservations[].Instances[].[InstanceId,InstanceType,State.Name,Tags[?Key==`Name`]|[0].Value]' --output table
  echo "[EKS Clusters]"
  aws eks list-clusters --region "$REGION" --output table
  echo "[Unattached EBS Volumes]"
  aws ec2 describe-volumes --region "$REGION" --filters Name=status,Values=available \
    --query 'Volumes[].[VolumeId,Size,VolumeType,CreateTime]' --output table
  echo "[Owned EBS Snapshots]"
  aws ec2 describe-snapshots --owner-ids self --region "$REGION" \
    --query 'Snapshots[].[SnapshotId,VolumeSize,StartTime,Description]' --output table
  echo '```'

  echo "## 4. 보안 · 로깅 · 스토리지 리소스 (WAFv2 · CloudWatch · S3 · Secrets)"
  echo '```text'
  echo "[WAFv2 WebACLs]"
  aws wafv2 list-web-acls --scope REGIONAL --region "$REGION" --query 'WebACLs[].[Name,Id]' --output table
  echo "[WAFv2 IPSets]"
  aws wafv2 list-ip-sets --scope REGIONAL --region "$REGION" --query 'IPSets[].[Name,Id]' --output table
  echo "[CloudWatch Log Groups]"
  aws logs describe-log-groups --region "$REGION" \
    --query 'logGroups[].[logGroupName,retentionInDays,storedBytes]' --output table
  echo "[S3 Buckets]"
  aws s3api list-buckets --query 'Buckets[].[Name,CreationDate]' --output table
  echo "[Secrets Manager]"
  aws secretsmanager list-secrets --region "$REGION" --query 'SecretList[].[Name,LastAccessedDate]' --output table
  echo '```'
} | tee "$REPORT_MD"

echo -e "\n[OK] 감사 리포트 저장 완료: ${REPORT_MD}"
