#!/usr/bin/env bash
set -euo pipefail

REGION="${AWS_REGION:-ap-northeast-2}"
ZLOGIN_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

pkill -f cw_to_nifi.py || true
pkill -f ":8889:.*:8889" || true

for tf_dir in "${ZLOGIN_ROOT}/Zoose/terraform-target" "${ZLOGIN_ROOT}/On-ks/aws-k3s-soc"; do
  if [ -f "${tf_dir}/terraform.tfstate" ]; then
    echo "--- Destroying ${tf_dir} ---"
    terraform -chdir="$tf_dir" destroy -auto-approve || true
  fi
done

for bucket in $(aws s3api list-buckets --query 'Buckets[?contains(Name,`zerolog`) || contains(Name,`zoose`)].Name' --output text); do
  aws s3 rb "s3://${bucket}" --force || true
done

for lg in $(aws logs describe-log-groups --region "$REGION" \
  --query 'logGroups[?contains(logGroupName,`zerolog`) || contains(logGroupName,`zoose`)].logGroupName' --output text); do
  aws logs delete-log-group --region "$REGION" --log-group-name "$lg" || true
done

for alloc in $(aws ec2 describe-addresses --region "$REGION" \
  --query 'Addresses[?AssociationId==null].AllocationId' --output text); do
  aws ec2 release-address --region "$REGION" --allocation-id "$alloc" || true
done

for vol in $(aws ec2 describe-volumes --region "$REGION" --filters Name=status,Values=available \
  --query 'Volumes[].VolumeId' --output text); do
  aws ec2 delete-volume --region "$REGION" --volume-id "$vol" || true
done

echo "[OK] Login-Local 담당 AWS 유휴 리소스 정리 완료 ($0)"
