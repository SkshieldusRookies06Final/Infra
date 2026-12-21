#!/usr/bin/env bash
set -euo pipefail

REGION="${AWS_REGION:-ap-northeast-2}"
TS=$(date +%Y%m%d_%H%M%S)
ZLOGIN_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SNAP_DIR="${ZLOGIN_ROOT}/infra/backups/snapshot_${TS}"
mkdir -p "${SNAP_DIR}/tfstate-soc" "${SNAP_DIR}/tfstate-zoose" "${SNAP_DIR}/waf" "${SNAP_DIR}/cw-logs" "${SNAP_DIR}/s3"

cp -f "${ZLOGIN_ROOT}/On-ks/aws-k3s-soc"/terraform.tfstate* "${ZLOGIN_ROOT}/On-ks/aws-k3s-soc"/terraform.tfvars "${SNAP_DIR}/tfstate-soc/" 2>/dev/null || true
cp -f "${ZLOGIN_ROOT}/Zoose/terraform-target"/terraform.tfstate* "${ZLOGIN_ROOT}/Zoose/terraform-target"/terraform.tfvars "${SNAP_DIR}/tfstate-zoose/" 2>/dev/null || true

for name in zerolog-soc-web-acl Login-acl; do
  ID=$(aws wafv2 list-web-acls --scope REGIONAL --region "$REGION" --query "WebACLs[?Name=='${name}'].Id" --output text)
  [ -n "$ID" ] && aws wafv2 get-web-acl --scope REGIONAL --region "$REGION" --name "$name" --id "$ID" > "${SNAP_DIR}/waf/${name}.json" 2>/dev/null || true
done

for lg in $(aws logs describe-log-groups --region "$REGION" \
  --query 'logGroups[?contains(logGroupName,`zerolog`) || contains(logGroupName,`zoose`)].logGroupName' --output text); do
  SAFE=$(echo "$lg" | tr '/' '_')
  aws logs filter-log-events --region "$REGION" --log-group-name "$lg" --limit 500 \
    --query 'events[].[timestamp,message]' --output json > "${SNAP_DIR}/cw-logs/${SAFE}.json" 2>/dev/null || true
done

for bucket in $(aws s3api list-buckets --query 'Buckets[?contains(Name,`zerolog`) || contains(Name,`zoose`)].Name' --output text); do
  mkdir -p "${SNAP_DIR}/s3/${bucket}"
  aws s3 sync "s3://${bucket}" "${SNAP_DIR}/s3/${bucket}/" --quiet || true
done

tar -czf "${ZLOGIN_ROOT}/infra/backups/snapshot_${TS}.tar.gz" -C "${ZLOGIN_ROOT}/infra/backups" "snapshot_${TS}"
rm -rf "${SNAP_DIR}"
echo "[OK] SOC · Zoose 백업 완료: ${ZLOGIN_ROOT}/infra/backups/snapshot_${TS}.tar.gz"
