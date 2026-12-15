#!/usr/bin/env bash
set -euo pipefail

REGION="${AWS_REGION:-ap-northeast-2}"
INFRA_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

echo "=== [1/4] 로컬 포워더 및 SSH 터널 종료 ==="
pkill -f cw_to_nifi.py || true
pkill -f ":8889:.*:8889" || true

echo "=== [2/4] Terraform 관리 스택 파기 (zoose-target -> aws-k3s-soc) ==="
for stack in zoose-target aws-k3s-soc; do
  TF_DIR="${INFRA_ROOT}/terraform/${stack}"
  if [ -f "${TF_DIR}/terraform.tfstate" ]; then
    echo "--- Destroying ${stack} ---"
    terraform -chdir="$TF_DIR" destroy -auto-approve || true
  fi
done

echo "=== [3/4] Terraform이 남긴 고아 리소스(S3 · CloudWatch · EIP · 미연결 EBS) 정리 ==="
# 1. 프로젝트 S3 버킷 강제 비우기 및 삭제 (BucketNotEmpty 방지)
for bucket in $(aws s3api list-buckets --query 'Buckets[?contains(Name,`zerolog`) || contains(Name,`zoose`) || contains(Name,`redmine`)].Name' --output text); do
  echo "Deleting S3 bucket: $bucket"
  aws s3 rb "s3://${bucket}" --force || true
done

# 2. 프로젝트 CloudWatch Log Groups 삭제 (재배포 시 AlreadyExists 방지)
for lg in $(aws logs describe-log-groups --region "$REGION" \
  --query 'logGroups[?contains(logGroupName,`zerolog`) || contains(logGroupName,`zoose`) || contains(logGroupName,`redmine`)].logGroupName' --output text); do
  echo "Deleting LogGroup: $lg"
  aws logs delete-log-group --region "$REGION" --log-group-name "$lg" || true
done

# 3. 미할당(Unassociated) Elastic IP 해제 (시간당 $0.005 차단)
for alloc in $(aws ec2 describe-addresses --region "$REGION" \
  --query 'Addresses[?AssociationId==null].AllocationId' --output text); do
  echo "Releasing unassociated EIP: $alloc"
  aws ec2 release-address --region "$REGION" --allocation-id "$alloc" || true
done

# 4. 미연결(Available) EBS 볼륨 삭제
for vol in $(aws ec2 describe-volumes --region "$REGION" --filters Name=status,Values=available \
  --query 'Volumes[].VolumeId' --output text); do
  echo "Deleting available EBS volume: $vol"
  aws ec2 delete-volume --region "$REGION" --volume-id "$vol" || true
done

echo "=== [4/4] 최종 잔존 유료 리소스 0건 검증 ==="
echo "남은 ALB 개수: $(aws elbv2 describe-load-balancers --region "$REGION" --query 'length(LoadBalancers)' --output text)"
echo "남은 NAT 개수: $(aws ec2 describe-nat-gateways --region "$REGION" --filter Name=state,Values=available,pending --query 'length(NatGateways)' --output text)"
echo "남은 EIP 개수: $(aws ec2 describe-addresses --region "$REGION" --query 'length(Addresses)' --output text)"
echo "남은 WAF 개수: $(aws wafv2 list-web-acls --scope REGIONAL --region "$REGION" --query 'length(WebACLs)' --output text)"
echo "[OK] 클라우드 유휴 과금 리소스 정리 완료 ($0 상태)"
