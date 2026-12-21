#!/usr/bin/env bash
set -uo pipefail

REGION="${REGION:-ap-northeast-2}"
ALL_REGIONS="${ALL_REGIONS:-0}"   # ALL_REGIONS=1 이면 활성 전 리전 핵심 과금 자원 추가 스캔

echo "=== [0] 인증 계정 확인 ==="
aws sts get-caller-identity --output table || { echo "[실패] AWS 인증 필요"; exit 1; }

audit_region() {
  local r="$1"
  echo ""
  echo "==================== REGION: $r ===================="

  # 1) 외부 트래픽 / 진입점
  echo "WAFv2(REGIONAL): $(aws wafv2 list-web-acls --scope REGIONAL --region "$r" --query 'length(WebACLs)' --output text)"
  echo "WAF IP Sets:     $(aws wafv2 list-ip-sets --scope REGIONAL --region "$r" --query 'length(IPSets)' --output text)"
  echo "API Gateway v2:  $(aws apigatewayv2 get-apis --region "$r" --query 'length(Items)' --output text 2>/dev/null || echo 'N/A')"

  # 2) 로드밸런서 / 오토스케일링
  echo "ALB/NLB (v2):    $(aws elbv2 describe-load-balancers --region "$r" --query 'length(LoadBalancers)' --output text)"
  echo "Target Groups:   $(aws elbv2 describe-target-groups --region "$r" --query 'length(TargetGroups)' --output text)"
  echo "Classic ELB:     $(aws elb describe-load-balancers --region "$r" --query 'length(LoadBalancerDescriptions)' --output text)"
  echo "ASG:             $(aws autoscaling describe-auto-scaling-groups --region "$r" --query 'length(AutoScalingGroups)' --output text)"

  # 3) 컴퓨팅
  echo "EKS Clusters:    $(aws eks list-clusters --region "$r" --query 'length(clusters)' --output text)"
  echo "EC2 (active):    $(aws ec2 describe-instances --region "$r" --filters Name=instance-state-name,Values=pending,running,stopping,stopped --query 'length(Reservations[].Instances[])' --output text)"
  echo "ECS Clusters:    $(aws ecs list-clusters --region "$r" --query 'length(clusterArns)' --output text)"
  echo "Launch Tmpls:    $(aws ec2 describe-launch-templates --region "$r" --query 'length(LaunchTemplates)' --output text)"

  # 4) 데이터 / 스토리지
  echo "RDS Instances:   $(aws rds describe-db-instances --region "$r" --query 'length(DBInstances)' --output text)"
  echo "RDS Clusters:    $(aws rds describe-db-clusters --region "$r" --query 'length(DBClusters)' --output text)"
  echo "RDS Snapshots:   $(aws rds describe-db-snapshots --region "$r" --snapshot-type manual --query 'length(DBSnapshots)' --output text)"
  echo "ElastiCache:     $(aws elasticache describe-cache-clusters --region "$r" --query 'length(CacheClusters)' --output text)"
  echo "EFS Filesystems: $(aws efs describe-file-systems --region "$r" --query 'length(FileSystems)' --output text)"
  echo "EBS (all):       $(aws ec2 describe-volumes --region "$r" --query 'length(Volumes)' --output text)"
  echo "EBS Snapshots:   $(aws ec2 describe-snapshots --region "$r" --owner-ids self --query 'length(Snapshots)' --output text)"
  echo "ECR Repos:       $(aws ecr describe-repositories --region "$r" --query 'length(repositories)' --output text)"

  local vaults
  vaults=$(aws backup list-backup-vaults --region "$r" --query 'BackupVaultList[].BackupVaultName' --output text 2>/dev/null || true)
  for v in $vaults; do
    echo "BackupVault($v): $(aws backup list-recovery-points-by-backup-vault --region "$r" --backup-vault-name "$v" --query 'length(RecoveryPoints)' --output text)"
  done

  # 5) 네트워크
  echo "NAT Gateways:    $(aws ec2 describe-nat-gateways --region "$r" --filter Name=state,Values=pending,available,deleting --query 'length(NatGateways)' --output text)"
  echo "EIP:             $(aws ec2 describe-addresses --region "$r" --query 'length(Addresses)' --output text)"
  echo "VPC Endpoints:   $(aws ec2 describe-vpc-endpoints --region "$r" --query 'length(VpcEndpoints)' --output text)"
  echo "VPN Connections: $(aws ec2 describe-vpn-connections --region "$r" --filters Name=state,Values=available,pending --query 'length(VpnConnections)' --output text)"
  echo "VPC (non-def):   $(aws ec2 describe-vpcs --region "$r" --filters Name=is-default,Values=false --query 'length(Vpcs)' --output text)"

  # 6) 공통 서비스
  echo "CFN Stacks:      $(aws cloudformation list-stacks --region "$r" --stack-status-filter CREATE_COMPLETE CREATE_FAILED ROLLBACK_COMPLETE ROLLBACK_FAILED UPDATE_COMPLETE UPDATE_ROLLBACK_COMPLETE UPDATE_ROLLBACK_FAILED DELETE_FAILED --query 'length(StackSummaries)' --output text)"
  echo "CloudTrail:      $(aws cloudtrail describe-trails --region "$r" --query 'length(trailList)' --output text)"
  echo "LogGroups:       $(aws logs describe-log-groups --region "$r" --query 'length(logGroups)' --output text)"
  echo "Secrets:         $(aws secretsmanager list-secrets --region "$r" --query 'length(SecretList)' --output text)"
  echo "ACM Certs:       $(aws acm list-certificates --region "$r" --query 'length(CertificateSummaryList)' --output text)"

  local cmk_count=0
  for k in $(aws kms list-keys --region "$r" --query 'Keys[].KeyId' --output text); do
    [ -z "$k" ] && continue
    read -r mgr state <<< "$(aws kms describe-key --region "$r" --key-id "$k" --query '[KeyMetadata.KeyManager,KeyMetadata.KeyState]' --output text 2>/dev/null || true)"
    if [ "${mgr:-}" = "CUSTOMER" ] && [ "${state:-}" != "PendingDeletion" ]; then
      echo "  - KMS CMK: $k ($state)"
      cmk_count=$((cmk_count + 1))
    fi
  done
  echo "KMS CMK(active): $cmk_count"
}

echo ""
echo "=== [글로벌 리소스] ==="
echo "S3 Buckets:      $(aws s3api list-buckets --query 'length(Buckets)' --output text)"
echo "Route53 Zones:   $(aws route53 list-hosted-zones --query 'length(HostedZones)' --output text)"
echo "CloudFront:      $(aws cloudfront list-distributions --query 'length(DistributionList.Items || `[]`)' --output text 2>/dev/null || echo 'N/A')"
echo "WAFv2(CF/global):$(aws wafv2 list-web-acls --scope CLOUDFRONT --region us-east-1 --query 'length(WebACLs)' --output text 2>/dev/null || echo 'N/A')"

audit_region "$REGION"

echo ""
echo "=== [태그 기반 잔존 ARN 목록 ($REGION)] ==="
aws resourcegroupstaggingapi get-resources --region "$REGION" \
  --query 'ResourceTagMappingList[].ResourceARN' --output table

if [ "$ALL_REGIONS" = "1" ]; then
  echo ""
  echo "=== [타 리전 핵심 과금 스캔] ==="
  for r in $(aws ec2 describe-regions --query 'Regions[].RegionName' --output text); do
    [ "$r" = "$REGION" ] && continue
    eks=$(aws eks list-clusters --region "$r" --query 'length(clusters)' --output text 2>/dev/null || echo 0)
    ec2=$(aws ec2 describe-instances --region "$r" --filters Name=instance-state-name,Values=pending,running,stopping,stopped --query 'length(Reservations[].Instances[])' --output text 2>/dev/null || echo 0)
    elb=$(aws elbv2 describe-load-balancers --region "$r" --query 'length(LoadBalancers)' --output text 2>/dev/null || echo 0)
    nat=$(aws ec2 describe-nat-gateways --region "$r" --filter Name=state,Values=pending,available --query 'length(NatGateways)' --output text 2>/dev/null || echo 0)
    ebs=$(aws ec2 describe-volumes --region "$r" --query 'length(Volumes)' --output text 2>/dev/null || echo 0)
    if [ "$eks$ec2$elb$nat$ebs" != "00000" ]; then
      echo "[$r] EKS=$eks EC2=$ec2 ALB/NLB=$elb NAT=$nat EBS=$ebs"
    fi
  done
fi
