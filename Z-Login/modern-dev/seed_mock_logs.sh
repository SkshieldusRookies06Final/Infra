#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MOCK_FILE="${SCRIPT_DIR}/mock/cef_mock_logs.ndjson"
API_BASE="${CONTROL_PLANE_URL:-http://localhost:8080}"
TENANT_ID="${INGEST_TENANT_ID:-juice-shop}"
INGEST_TOKEN="${INGEST_TOKEN:-zl_live_juiceshop_ingest_token_2026}"
CMD="${1:-seed}"

case "$CMD" in
  seed)
    if [ ! -f "$MOCK_FILE" ]; then
      echo "[ERROR] Mock 파일을 찾을 수 없습니다: $MOCK_FILE" >&2
      exit 1
    fi
    RUN_TAG="$(date +%s)"
    PAYLOAD="$(sed "s/cef-\([a-z0-9-]*\)/cef-\1-${RUN_TAG}/g" "$MOCK_FILE")"
    RESP="$(curl -sS -X POST "${API_BASE}/api/v1/logs" \
      -H "Content-Type: application/x-ndjson" \
      -H "X-Tenant-ID: ${TENANT_ID}" \
      -H "Authorization: Bearer ${INGEST_TOKEN}" \
      --data-binary "${PAYLOAD}")"
    echo "[seed_mock_logs] 적재 결과: ${RESP}"
    ;;
  clear)
    curl -sf -X DELETE "http://localhost:9200/logs-waf-*,logs-cloudtrail-*,logs-fluent-*,logs-dlq" >/dev/null 2>&1 || true
    echo "[seed_mock_logs] Elasticsearch logs-* 테스트 인덱스 초기화 완료"
    ;;
  *)
    echo "사용법: $0 {seed|clear}"
    exit 1
    ;;
esac
