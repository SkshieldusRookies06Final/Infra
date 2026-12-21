#!/usr/bin/env bash
set -euo pipefail

TARGET_URL="${1:?사용법: bash run-gotestwaf.sh http://<zoose-target-alb-dns>}"
REPORT_DIR="${2:-./gotestwaf-reports}"
mkdir -p "$REPORT_DIR"

docker run --rm \
  -v "$(cd "$REPORT_DIR" && pwd):/app/reports" \
  wallarm/gotestwaf:latest \
  --url="${TARGET_URL}" \
  --workers=1 \
  --sendDelay=550 \
  --blockStatusCodes=403 \
  --noEmailReport \
  --includePayloads=true \
  --reportFormat=pdf \
  --reportPath=/app/reports \
  --reportName="zerolog_gotestwaf_$(date +%Y%m%d_%H%M%S)"
