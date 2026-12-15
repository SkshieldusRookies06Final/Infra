#!/usr/bin/env bash
set -euo pipefail

REGION="${AWS_REGION:-ap-northeast-2}"
TS=$(date +%Y%m%d_%H%M%S)
INFRA_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SNAP_DIR="${INFRA_ROOT}/backups/snapshot_${TS}"
mkdir -p "${SNAP_DIR}/terraform-state" "${SNAP_DIR}/waf-config" "${SNAP_DIR}/cloudwatch-logs" "${SNAP_DIR}/s3-cloudtrail"

echo "=== [1/4] 로컬 Terraform State & tfvars 백업 ==="
for stack in aws-k3s-soc zoose-target; do
  TF_DIR="${INFRA_ROOT}/terraform/${stack}"
  if [ -d "$TF_DIR" ]; then
    mkdir -p "${SNAP_DIR}/terraform-state/${stack}"
    cp -f "${TF_DIR}"/terraform.tfstate* "${SNAP_DIR}/terraform-state/${stack}/" 2>/dev/null || true
    cp -f "${TF_DIR}"/terraform.tfvars "${SNAP_DIR}/terraform-state/${stack}/" 2>/dev/null || true
  fi
done

echo "=== [2/4] WAFv2 WebACL 및 IPSet 규칙 JSON 백업 ==="
aws wafv2 list-web-acls --scope REGIONAL --region "$REGION" --output json > "${SNAP_DIR}/waf-config/web_acls_list.json"
for row in $(aws wafv2 list-web-acls --scope REGIONAL --region "$REGION" --query 'WebACLs[].[Name,Id]' --output text); do
  NAME=$(echo "$row" | awk '{print $1}')
  ID=$(echo "$row" | awk '{print $2}')
  [ -n "$NAME" ] && [ -n "$ID" ] && \
    aws wafv2 get-web-acl --scope REGIONAL --region "$REGION" --name "$NAME" --id "$ID" \
      > "${SNAP_DIR}/waf-config/webacl_${NAME}.json" 2>/dev/null || true
done

echo "=== [3/4] CloudWatch Logs (WAF · CloudTrail) 최근 이벤트 백업 ==="
for lg in $(aws logs describe-log-groups --region "$REGION" \
  --query 'logGroups[?contains(logGroupName,`zerolog`) || contains(logGroupName,`zoose`) || contains(logGroupName,`redmine`)].logGroupName' --output text); do
  SAFE_NAME=$(echo "$lg" | tr '/' '_')
  aws logs filter-log-events --region "$REGION" --log-group-name "$lg" --limit 500 \
    --query 'events[].[timestamp,message]' --output json > "${SNAP_DIR}/cloudwatch-logs/${SAFE_NAME}.json" 2>/dev/null || true
done

echo "=== [4/4] 프로젝트 S3 버킷(CloudTrail 등) 동기화 백업 ==="
for bucket in $(aws s3api list-buckets --query 'Buckets[?contains(Name,`zerolog`) || contains(Name,`zoose`) || contains(Name,`redmine`)].Name' --output text); do
  mkdir -p "${SNAP_DIR}/s3-cloudtrail/${bucket}"
  aws s3 sync "s3://${bucket}" "${SNAP_DIR}/s3-cloudtrail/${bucket}/" --quiet || true
done

tar -czf "${INFRA_ROOT}/backups/snapshot_${TS}.tar.gz" -C "${INFRA_ROOT}/backups" "snapshot_${TS}"
rm -rf "${SNAP_DIR}"
echo "[OK] 전체 백업 아카이브 완료: ${INFRA_ROOT}/backups/snapshot_${TS}.tar.gz"
