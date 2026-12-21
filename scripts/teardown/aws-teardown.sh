#!/usr/bin/env bash
set -uo pipefail

REGION="${REGION:-ap-northeast-2}"
DRY_RUN="${DRY_RUN:-1}"         # 1=조회만, 0=실제 삭제
DELETE_S3="${DELETE_S3:-0}"     # 1이면 S3 버킷까지 삭제 (백업 보존 시 0 유지)
DELETE_VPC="${DELETE_VPC:-0}"   # 1이면 기본(Default) 외 VPC·서브넷·IGW·SG까지 삭제

run() {
  if [ "$DRY_RUN" = "1" ]; then
    echo "  [DRY-RUN] $*"
  else
    echo "  [EXEC] $*"
    "$@"
  fi
}

echo "=== 인증 확인 ==="
IDENTITY=$(aws sts get-caller-identity --output text --query '[Account,Arn]') || { echo "[실패] AWS 인증 필요"; exit 1; }
echo "대상: $IDENTITY | 리전: $REGION | DRY_RUN=$DRY_RUN | DELETE_S3=$DELETE_S3 | DELETE_VPC=$DELETE_VPC"

if [ "$DRY_RUN" = "0" ]; then
  read -r -p "위 계정의 리소스를 실제로 삭제합니다. 계속하려면 yes 입력: " confirm
  [ "$confirm" = "yes" ] || { echo "중단함"; exit 0; }
fi

# ------------------------------------------------------------
# 1. 외부 트래픽 차단 (WAFv2 연결 해제/삭제, IPSet, CloudFront 안내)
# ------------------------------------------------------------
echo ""
echo "=== [1/8] 외부 트래픽 차단 ==="
aws wafv2 list-web-acls --scope REGIONAL --region "$REGION" \
  --query 'WebACLs[].[Name,Id,ARN]' --output text | while IFS=$'\t' read -r name id arn; do
  [ -z "${id:-}" ] && continue
  for res in $(aws wafv2 list-resources-for-web-acl --region "$REGION" --web-acl-arn "$arn" \
    --resource-type APPLICATION_LOAD_BALANCER --query 'ResourceArns[]' --output text 2>/dev/null); do
    run aws wafv2 disassociate-web-acl --region "$REGION" --resource-arn "$res" || true
  done
  lock=$(aws wafv2 get-web-acl --scope REGIONAL --region "$REGION" --name "$name" --id "$id" --query 'LockToken' --output text 2>/dev/null || true)
  [ -n "${lock:-}" ] && run aws wafv2 delete-web-acl --scope REGIONAL --region "$REGION" --name "$name" --id "$id" --lock-token "$lock" || true
done

aws wafv2 list-ip-sets --scope REGIONAL --region "$REGION" \
  --query 'IPSets[].[Name,Id]' --output text | while IFS=$'\t' read -r name id; do
  [ -z "${id:-}" ] && continue
  lock=$(aws wafv2 get-ip-set --scope REGIONAL --region "$REGION" --name "$name" --id "$id" --query 'LockToken' --output text 2>/dev/null || true)
  [ -n "${lock:-}" ] && run aws wafv2 delete-ip-set --scope REGIONAL --region "$REGION" --name "$name" --id "$id" --lock-token "$lock" || true
done

# CloudFront / 글로벌 WAF가 있을 경우 안내만 출력 (전파 시간으로 수동 비활성화 권장)
cf_cnt=$(aws cloudfront list-distributions --query 'length(DistributionList.Items || `[]`)' --output text 2>/dev/null || echo 0)
[ "$cf_cnt" != "0" ] && echo "  [확인 필요] CloudFront 배포 ${cf_cnt}개 존재 — 비활성화 후 삭제 필요"
r53_cnt=$(aws route53 list-hosted-zones --query 'length(HostedZones)' --output text 2>/dev/null || echo 0)
[ "$r53_cnt" != "0" ] && echo "  [확인 필요] Route53 호스팅 영역 ${r53_cnt}개 존재 — 레코드 삭제 후 제거 필요"

# ------------------------------------------------------------
# 2. 앱 중단 (K8s 워크로드·Ingress·LoadBalancer Service·PVC 선행 정리)
# ------------------------------------------------------------
echo ""
echo "=== [2/8] 앱 중단 (K8s Ingress / LB Service / PVC 선행 정리) ==="
if command -v kubectl >/dev/null 2>&1; then
  for c in $(aws eks list-clusters --region "$REGION" --query 'clusters[]' --output text); do
    [ -z "$c" ] && continue
    echo "  -> EKS 클러스터 접속 시도: $c"
    if [ "$DRY_RUN" = "1" ]; then
      echo "  [DRY-RUN] kubectl delete ingress,svc(LoadBalancer),pvc --all-namespaces ($c)"
    else
      if aws eks update-kubeconfig --region "$REGION" --name "$c" >/dev/null 2>&1; then
        kubectl delete ingress --all --all-namespaces --timeout=120s 2>/dev/null || true
        kubectl get svc --all-namespaces -o jsonpath='{range .items[?(@.spec.type=="LoadBalancer")]}{.metadata.namespace}{" "}{.metadata.name}{"\n"}{end}' 2>/dev/null | \
          while read -r ns svc; do
            [ -n "${svc:-}" ] && kubectl delete svc -n "$ns" "$svc" --timeout=120s || true
          done
        kubectl delete pvc --all --all-namespaces --timeout=120s 2>/dev/null || true
      else
        echo "  [건너뜀] $c kubeconfig 갱신/API 접근 불가"
      fi
    fi
  done
else
  echo "  [건너뜀] kubectl 미설치 — AWS API 단계로 진행"
fi

# ------------------------------------------------------------
# 3. ELB 및 자동 스케일링 제거 (Listener -> LB -> 대기 -> TG, ASG)
# ------------------------------------------------------------
echo ""
echo "=== [3/8] ELB 및 자동 스케일링 제거 ==="
for lb in $(aws elbv2 describe-load-balancers --region "$REGION" --query 'LoadBalancers[].LoadBalancerArn' --output text); do
  [ -z "$lb" ] && continue
  for ls in $(aws elbv2 describe-listeners --region "$REGION" --load-balancer-arn "$lb" --query 'Listeners[].ListenerArn' --output text 2>/dev/null); do
    [ -n "$ls" ] && run aws elbv2 delete-listener --region "$REGION" --listener-arn "$ls" || true
  done
  run aws elbv2 delete-load-balancer --region "$REGION" --load-balancer-arn "$lb" || true
  [ "$DRY_RUN" = "0" ] && aws elbv2 wait load-balancers-deleted --region "$REGION" --load-balancer-arns "$lb" || true
done

for tg in $(aws elbv2 describe-target-groups --region "$REGION" --query 'TargetGroups[].TargetGroupArn' --output text); do
  [ -n "$tg" ] && run aws elbv2 delete-target-group --region "$REGION" --target-group-arn "$tg" || true
done

for clb in $(aws elb describe-load-balancers --region "$REGION" --query 'LoadBalancerDescriptions[].LoadBalancerName' --output text); do
  [ -n "$clb" ] && run aws elb delete-load-balancer --region "$REGION" --load-balancer-name "$clb" || true
done

for asg in $(aws autoscaling describe-auto-scaling-groups --region "$REGION" --query 'AutoScalingGroups[].AutoScalingGroupName' --output text); do
  [ -n "$asg" ] && run aws autoscaling delete-auto-scaling-group --region "$REGION" --auto-scaling-group-name "$asg" --force-delete || true
done

# ------------------------------------------------------------
# 4. 컴퓨팅 리소스 제거 (EKS 노드그룹·Fargate·클러스터, EC2, Launch Template)
# ------------------------------------------------------------
echo ""
echo "=== [4/8] 컴퓨팅 리소스 제거 ==="
for c in $(aws eks list-clusters --region "$REGION" --query 'clusters[]' --output text); do
  [ -z "$c" ] && continue
  for ng in $(aws eks list-nodegroups --region "$REGION" --cluster-name "$c" --query 'nodegroups[]' --output text 2>/dev/null); do
    [ -z "$ng" ] && continue
    run aws eks delete-nodegroup --region "$REGION" --cluster-name "$c" --nodegroup-name "$ng" || true
    [ "$DRY_RUN" = "0" ] && aws eks wait nodegroup-deleted --region "$REGION" --cluster-name "$c" --nodegroup-name "$ng" || true
  done
  for fp in $(aws eks list-fargate-profiles --region "$REGION" --cluster-name "$c" --query 'fargateProfileNames[]' --output text 2>/dev/null); do
    [ -z "$fp" ] && continue
    run aws eks delete-fargate-profile --region "$REGION" --cluster-name "$c" --fargate-profile-name "$fp" || true
    [ "$DRY_RUN" = "0" ] && aws eks wait fargate-profile-deleted --region "$REGION" --cluster-name "$c" --fargate-profile-name "$fp" || true
  done
  run aws eks delete-cluster --region "$REGION" --name "$c" || true
  [ "$DRY_RUN" = "0" ] && aws eks wait cluster-deleted --region "$REGION" --name "$c" || true
done

ec2_ids=$(aws ec2 describe-instances --region "$REGION" \
  --filters "Name=instance-state-name,Values=pending,running,stopping,stopped" \
  --query 'Reservations[].Instances[].InstanceId' --output text)
if [ -n "${ec2_ids:-}" ]; then
  run aws ec2 terminate-instances --region "$REGION" --instance-ids $ec2_ids || true
  [ "$DRY_RUN" = "0" ] && aws ec2 wait instance-terminated --region "$REGION" --instance-ids $ec2_ids || true
fi

for lt in $(aws ec2 describe-launch-templates --region "$REGION" --query 'LaunchTemplates[].LaunchTemplateId' --output text); do
  [ -n "$lt" ] && run aws ec2 delete-launch-template --region "$REGION" --launch-template-id "$lt" || true
done

# ------------------------------------------------------------
# 5. Data 및 Storage 제거 (RDS, ElastiCache, EFS, EBS, Snapshot, ECR, Backup, S3)
# ------------------------------------------------------------
echo ""
echo "=== [5/8] Data 및 Storage 제거 ==="
for db in $(aws rds describe-db-instances --region "$REGION" --query 'DBInstances[].DBInstanceIdentifier' --output text); do
  [ -n "$db" ] && run aws rds delete-db-instance --region "$REGION" --db-instance-identifier "$db" --skip-final-snapshot --delete-automated-backups || true
done
for dbc in $(aws rds describe-db-clusters --region "$REGION" --query 'DBClusters[].DBClusterIdentifier' --output text); do
  [ -n "$dbc" ] && run aws rds delete-db-cluster --region "$REGION" --db-cluster-identifier "$dbc" --skip-final-snapshot || true
done
for snap in $(aws rds describe-db-snapshots --region "$REGION" --snapshot-type manual --query 'DBSnapshots[].DBSnapshotIdentifier' --output text); do
  [ -n "$snap" ] && run aws rds delete-db-snapshot --region "$REGION" --db-snapshot-identifier "$snap" || true
done

for cc in $(aws elasticache describe-cache-clusters --region "$REGION" --query 'CacheClusters[].CacheClusterId' --output text); do
  [ -n "$cc" ] && run aws elasticache delete-cache-cluster --region "$REGION" --cache-cluster-id "$cc" || true
done

for fs in $(aws efs describe-file-systems --region "$REGION" --query 'FileSystems[].FileSystemId' --output text); do
  [ -z "$fs" ] && continue
  for ap in $(aws efs describe-access-points --region "$REGION" --file-system-id "$fs" --query 'AccessPoints[].AccessPointId' --output text 2>/dev/null); do
    [ -n "$ap" ] && run aws efs delete-access-point --region "$REGION" --access-point-id "$ap" || true
  done
  for mt in $(aws efs describe-mount-targets --region "$REGION" --file-system-id "$fs" --query 'MountTargets[].MountTargetId' --output text 2>/dev/null); do
    [ -n "$mt" ] && run aws efs delete-mount-target --region "$REGION" --mount-target-id "$mt" || true
  done
  if [ "$DRY_RUN" = "0" ]; then
    while [ "$(aws efs describe-mount-targets --region "$REGION" --file-system-id "$fs" --query 'length(MountTargets)' --output text 2>/dev/null)" != "0" ]; do
      sleep 5
    done
  fi
  run aws efs delete-file-system --region "$REGION" --file-system-id "$fs" || true
done

for vol in $(aws ec2 describe-volumes --region "$REGION" --filters "Name=status,Values=available" --query 'Volumes[].VolumeId' --output text); do
  [ -n "$vol" ] && run aws ec2 delete-volume --region "$REGION" --volume-id "$vol" || true
done

for snap in $(aws ec2 describe-snapshots --region "$REGION" --owner-ids self --query 'Snapshots[].SnapshotId' --output text); do
  [ -n "$snap" ] && run aws ec2 delete-snapshot --region "$REGION" --snapshot-id "$snap" || true
done

for repo in $(aws ecr describe-repositories --region "$REGION" --query 'repositories[].repositoryName' --output text); do
  [ -n "$repo" ] && run aws ecr delete-repository --region "$REGION" --repository-name "$repo" --force || true
done

for vault in $(aws backup list-backup-vaults --region "$REGION" --query 'BackupVaultList[].BackupVaultName' --output text 2>/dev/null); do
  for rp in $(aws backup list-recovery-points-by-backup-vault --region "$REGION" --backup-vault-name "$vault" --query 'RecoveryPoints[].RecoveryPointArn' --output text 2>/dev/null); do
    [ -z "$rp" ] && continue
    # aws/efs/automatic-backup-vault 등 Explicit Deny 볼트는 실패해도 무시하고 진행
    run aws backup delete-recovery-point --region "$REGION" --backup-vault-name "$vault" --recovery-point-arn "$rp" || echo "  [안내] 수동 삭제 차단(자동 만료 대기): $vault"
  done
done

if [ "$DELETE_S3" = "1" ]; then
  for b in $(aws s3api list-buckets --query 'Buckets[].Name' --output text); do
    [ -n "$b" ] && run aws s3 rb "s3://$b" --force || echo "  [안내] 버전 관리 버킷일 경우 버전 객체 선행 삭제 필요: $b"
  done
else
  s3_cnt=$(aws s3api list-buckets --query 'length(Buckets)' --output text)
  [ "$s3_cnt" != "0" ] && echo "  [보존] S3 버킷 ${s3_cnt}개 유지됨 (삭제 시 DELETE_S3=1)"
fi

# ------------------------------------------------------------
# 6. 네트워크 리소스 제거 (NAT, VPC Endpoint, VPN, EIP, 선택 시 비기본 VPC)
# ------------------------------------------------------------
echo ""
echo "=== [6/8] 네트워크 리소스 제거 ==="
for nat in $(aws ec2 describe-nat-gateways --region "$REGION" --filter "Name=state,Values=pending,available" --query 'NatGateways[].NatGatewayId' --output text); do
  [ -z "$nat" ] && continue
  run aws ec2 delete-nat-gateway --region "$REGION" --nat-gateway-id "$nat" || true
  if [ "$DRY_RUN" = "0" ]; then
    while [ "$(aws ec2 describe-nat-gateways --region "$REGION" --nat-gateway-ids "$nat" --query 'NatGateways[0].State' --output text 2>/dev/null)" != "deleted" ]; do
      sleep 10
    done
  fi
done

vpce_ids=$(aws ec2 describe-vpc-endpoints --region "$REGION" --query 'VpcEndpoints[].VpcEndpointId' --output text)
[ -n "${vpce_ids:-}" ] && run aws ec2 delete-vpc-endpoints --region "$REGION" --vpc-endpoint-ids $vpce_ids || true

for vpn in $(aws ec2 describe-vpn-connections --region "$REGION" --filters "Name=state,Values=available,pending" --query 'VpnConnections[].VpnConnectionId' --output text); do
  [ -n "$vpn" ] && run aws ec2 delete-vpn-connection --region "$REGION" --vpn-connection-id "$vpn" || true
done

for alloc in $(aws ec2 describe-addresses --region "$REGION" --query 'Addresses[].AllocationId' --output text); do
  [ -n "$alloc" ] && run aws ec2 release-address --region "$REGION" --allocation-id "$alloc" || true
done

if [ "$DELETE_VPC" = "1" ]; then
  for vpc in $(aws ec2 describe-vpcs --region "$REGION" --filters "Name=is-default,Values=false" --query 'Vpcs[].VpcId' --output text); do
    [ -z "$vpc" ] && continue
    for igw in $(aws ec2 describe-internet-gateways --region "$REGION" --filters "Name=attachment.vpc-id,Values=$vpc" --query 'InternetGateways[].InternetGatewayId' --output text); do
      run aws ec2 detach-internet-gateway --region "$REGION" --internet-gateway-id "$igw" --vpc-id "$vpc" || true
      run aws ec2 delete-internet-gateway --region "$REGION" --internet-gateway-id "$igw" || true
    done
    for sub in $(aws ec2 describe-subnets --region "$REGION" --filters "Name=vpc-id,Values=$vpc" --query 'Subnets[].SubnetId' --output text); do
      run aws ec2 delete-subnet --region "$REGION" --subnet-id "$sub" || true
    done
    for rt in $(aws ec2 describe-route-tables --region "$REGION" --filters "Name=vpc-id,Values=$vpc" --query 'RouteTables[?Associations[0].Main!=`true`].RouteTableId' --output text); do
      run aws ec2 delete-route-table --region "$REGION" --route-table-id "$rt" || true
    done
    for sg in $(aws ec2 describe-security-groups --region "$REGION" --filters "Name=vpc-id,Values=$vpc" --query 'SecurityGroups[?GroupName!=`default`].GroupId' --output text); do
      run aws ec2 delete-security-group --region "$REGION" --group-id "$sg" || true
    done
    run aws ec2 delete-vpc --region "$REGION" --vpc-id "$vpc" || true
  done
fi

# ------------------------------------------------------------
# 7. 공통 서비스 제거 (CloudFormation 종료보호 해제 후 삭제, CloudTrail, Logs, Secrets, KMS CMK)
# ------------------------------------------------------------
echo ""
echo "=== [7/8] 공통 서비스 제거 ==="
for st in $(aws cloudformation list-stacks --region "$REGION" \
  --stack-status-filter CREATE_COMPLETE CREATE_FAILED ROLLBACK_COMPLETE ROLLBACK_FAILED UPDATE_COMPLETE UPDATE_ROLLBACK_COMPLETE UPDATE_ROLLBACK_FAILED DELETE_FAILED \
  --query 'StackSummaries[].StackName' --output text); do
  [ -z "$st" ] && continue
  run aws cloudformation update-termination-protection --region "$REGION" --no-enable-termination-protection --stack-name "$st" || true
  run aws cloudformation delete-stack --region "$REGION" --stack-name "$st" || true
done

for tr in $(aws cloudtrail describe-trails --region "$REGION" --query 'trailList[].Name' --output text); do
  [ -z "$tr" ] && continue
  run aws cloudtrail stop-logging --region "$REGION" --name "$tr" || true
  run aws cloudtrail delete-trail --region "$REGION" --name "$tr" || true
done

for lg in $(aws logs describe-log-groups --region "$REGION" --query 'logGroups[].logGroupName' --output text); do
  [ -n "$lg" ] && run aws logs delete-log-group --region "$REGION" --log-group-name "$lg" || true
done

for sec in $(aws secretsmanager list-secrets --region "$REGION" --query 'SecretList[].ARN' --output text); do
  [ -n "$sec" ] && run aws secretsmanager delete-secret --region "$REGION" --secret-id "$sec" --force-delete-without-recovery || true
done

for k in $(aws kms list-keys --region "$REGION" --query 'Keys[].KeyId' --output text); do
  read -r mgr state <<< "$(aws kms describe-key --region "$REGION" --key-id "$k" --query '[KeyMetadata.KeyManager,KeyMetadata.KeyState]' --output text)"
  if [ "$mgr" = "CUSTOMER" ] && [ "$state" != "PendingDeletion" ]; then
    run aws kms schedule-key-deletion --region "$REGION" --key-id "$k" --pending-window-in-days 7 || true
  fi
done

# ------------------------------------------------------------
# 8. 최종 검증 (aws-audit.sh 재호출)
# ------------------------------------------------------------
echo ""
echo "=== [8/8] 최종 검증 ==="
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -x "$SCRIPT_DIR/../verify/aws-audit.sh" ]; then
  REGION="$REGION" "$SCRIPT_DIR/../verify/aws-audit.sh"
else
  echo "  (../verify/aws-audit.sh가 있으면 자동 실행됩니다)"
fi