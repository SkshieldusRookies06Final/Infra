#!/usr/bin/env bash
set -euo pipefail

# 기본값 (환경변수 또는 CLI 인자로 덮어쓰기 가능)
TARGET_URL="${TARGET_URL:-http://localhost:18080}"
PROFILE="${1:-standard}"       # light | standard | full | owasp | custom
TEST_SET="${TEST_SET:-}"        # 직접 지정 시 예: owasp, owasp-api, community 등
WORKERS="${WORKERS:-}"          # 동시 요청 수
SEND_DELAY="${SEND_DELAY:-}"    # 요청 간 지연(ms)
BLOCK_CODES="${BLOCK_CODES:-403}"
REPORT_DIR="${REPORT_DIR:-./reports/gotestwaf}"
REPORT_FORMAT="${REPORT_FORMAT:-pdf}" # all | html,pdf,json
DRY_RUN="${DRY_RUN:-0}"         # 1이면 실행 명령어만 출력

usage() {
  cat <<'EOF'
사용법:
  ./run-gotestwaf.sh [PROFILE]

프로파일:
  light     : 빠른 스모크 점검 (workers=2, delay=200ms, owasp)
  standard  : 기본 균형 점검   (workers=4, delay=50ms,  owasp)
  full      : 전체 범위 점검   (workers=6, delay=10ms,  all / 전체 테스트셋)
  owasp     : OWASP 집중 점검  (workers=4, delay=50ms,  owasp)
  custom    : TEST_SET / WORKERS / SEND_DELAY 환경변수 직접 지정

환경변수 예시:
  TARGET_URL=http://localhost:18080 \
  WORKERS=3 \
  SEND_DELAY=100 \
  BLOCK_CODES=403,406,429 \
  ./run-gotestwaf.sh standard
EOF
}

case "$PROFILE" in
  light)
    DEFAULT_WORKERS=2
    DEFAULT_DELAY=200
    DEFAULT_TEST_SET="owasp"
    ;;
  standard)
    DEFAULT_WORKERS=4
    DEFAULT_DELAY=50
    DEFAULT_TEST_SET="owasp"
    ;;
  full)
    DEFAULT_WORKERS=6
    DEFAULT_DELAY=10
    DEFAULT_TEST_SET=""   # 비우면 GoTestWaf 기본 전체 테스트셋 수행
    ;;
  owasp)
    DEFAULT_WORKERS=4
    DEFAULT_DELAY=50
    DEFAULT_TEST_SET="owasp"
    ;;
  custom)
    DEFAULT_WORKERS=2
    DEFAULT_DELAY=100
    DEFAULT_TEST_SET="owasp"
    ;;
  -h|--help|help)
    usage
    exit 0
    ;;
  *)
    echo "[ERROR] 알 수 없는 프로파일: $PROFILE"
    usage
    exit 1
    ;;
esac

WORKERS="${WORKERS:-$DEFAULT_WORKERS}"
SEND_DELAY="${SEND_DELAY:-$DEFAULT_DELAY}"
TEST_SET="${TEST_SET:-$DEFAULT_TEST_SET}"

TS="$(date +%Y%m%d_%H%M%S)"
REPORT_NAME="waf-${PROFILE}-${TS}"
mkdir -p "$REPORT_DIR"

# GoTestWaf 인자 구성
ARGS=(
  "--url=${TARGET_URL}"
  "--blockStatusCodes=${BLOCK_CODES}"
  "--workers=${WORKERS}"
  "--sendDelay=${SEND_DELAY}"
  "--reportFormat=${REPORT_FORMAT}"
  "--reportName=${REPORT_NAME}"
  "--reportPath=/app/reports"
  "--noEmailReport"
)

# 테스트셋 지정 (비어 있으면 전체 수행)
if [ -n "$TEST_SET" ]; then
  ARGS+=("--testSet=${TEST_SET}")
fi


echo "=== GoTestWaf 실행 설정 ==="
echo "- Target      : ${TARGET_URL}"
echo "- Profile     : ${PROFILE}"
echo "- TestSet     : ${TEST_SET:-ALL (기본 전체)}"
echo "- Workers     : ${WORKERS}"
echo "- SendDelay   : ${SEND_DELAY}ms"
echo "- BlockCodes  : ${BLOCK_CODES}"
echo "- ReportDir   : ${REPORT_DIR}"
echo "- ReportName  : ${REPORT_NAME} (${REPORT_FORMAT})"
echo "==========================="

if [ "$DRY_RUN" = "1" ]; then
  echo "[DRY_RUN] docker run --rm --network host -v \"$(cd "$REPORT_DIR" && pwd):/app/reports\" wallarm/gotestwaf ${ARGS[*]}"
  exit 0
fi

# 대상 헬스체크 (권고)
HTTP_CHECK=$(curl -s -o /dev/null -w "%{http_code}" "${TARGET_URL}/healthz" || echo "000")
echo "[INFO] 사전 헬스체크 (${TARGET_URL}/healthz): HTTP ${HTTP_CHECK}"

docker run --rm --network host \
  -v "$(cd "$REPORT_DIR" && pwd):/app/reports" \
  wallarm/gotestwaf \
  "${ARGS[@]}"

echo ""
echo "[DONE] 생성된 리포트:"
ls -lh "${REPORT_DIR}/${REPORT_NAME}"* 2>/dev/null || ls -lh "$REPORT_DIR"