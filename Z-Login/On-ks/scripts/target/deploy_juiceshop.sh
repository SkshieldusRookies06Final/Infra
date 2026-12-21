#!/usr/bin/env bash
set -euo pipefail

INSTANCE_ID="${INSTANCE_ID:-}"
AWS_REGION="${AWS_REGION:-ap-northeast-2}"

if [[ -n "${INSTANCE_ID}" ]]; then
  aws ec2 modify-instance-metadata-options \
    --region "${AWS_REGION}" \
    --instance-id "${INSTANCE_ID}" \
    --http-tokens required \
    --http-put-response-hop-limit 1 \
    --http-endpoint enabled
  echo "[OK] IMDSv2 required + hop-limit=1 적용 (${INSTANCE_ID})"
fi

mkdir -p /var/log/juice-shop
docker compose -f "$(dirname "$0")/../../target/juice-shop/docker-compose.yml" up -d
