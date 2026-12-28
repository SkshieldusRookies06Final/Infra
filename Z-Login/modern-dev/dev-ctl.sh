#!/usr/bin/env bash
set -euo pipefail

DEV_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${DEV_DIR}/../.." && pwd)"

FRONT_IMAGE_NAME="zerolog-frontend"
BACK_IMAGE_NAME="zerolog-backend-spring"
DEFAULT_HUB_USER="bluejck10113"
DEFAULT_TAG="dev"

# Docker 우선 감지, 없으면 nerdctl 폴백
if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  RUNTIME="docker"
elif command -v nerdctl >/dev/null 2>&1; then
  RUNTIME="nerdctl"
else
  echo "[ERROR] 실행 중인 Docker 데몬 또는 nerdctl을 찾을 수 없습니다." >&2
  exit 1
fi

bootstrap_env() {
  python3 - "$DEV_DIR/.env" "$REPO_ROOT/SSOT/env/global.env" "$REPO_ROOT/SSOT/env/local.override.env" <<'PY'
import sys
from pathlib import Path

out_path = Path(sys.argv[1])
sources = [Path(p) for p in sys.argv[2:]]
defaults = {
    "CONTROL_PLANE_PORT": "8080",
    "AWS_OFFLINE": "1",
}
m, order = {}, []
for src in sources:
    if not src.exists():
        continue
    for line in src.read_text(encoding="utf-8").splitlines():
        s = line.strip()
        if not s or s.startswith("#") or "=" not in s:
            continue
        k, v = s.split("=", 1)
        if k not in m:
            order.append(k)
        m[k] = v

for k, v in defaults.items():
    if k not in m:
        order.append(k)
        m[k] = v

out_path.write_text("\n".join(f"{k}={m[k]}" for k in order) + "\n", encoding="utf-8")
PY

  if [ ! -f "$DEV_DIR/.env.secrets" ]; then
    if [ -f "$REPO_ROOT/SSOT/env/secrets.env.example" ]; then
      cp "$REPO_ROOT/SSOT/env/secrets.env.example" "$DEV_DIR/.env.secrets"
      echo "[Init] Created $DEV_DIR/.env.secrets from SSOT/env/secrets.env.example"
    fi
  fi

  set -a
  [ -f "$DEV_DIR/.env" ] && source "$DEV_DIR/.env"
  [ -f "$DEV_DIR/.env.secrets" ] && source "$DEV_DIR/.env.secrets"
  set +a
}

dc() {
  local merged
  merged=$(mktemp /tmp/zerolog-dev-env.XXXXXX)
  cat "$DEV_DIR/.env" "$DEV_DIR/.env.secrets" > "$merged"
  "$RUNTIME" compose --env-file "$merged" "$@"
  local rc=$?
  rm -f "$merged"
  return $rc
}

ensure_topics() {
  echo "=== Kafka 7종 G-01 토픽 확인 및 생성 ==="
  for i in $(seq 1 20); do
    if "$RUNTIME" exec nifi-kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list >/dev/null 2>&1; then
      break
    fi
    sleep 2
  done
  for t in "${KAFKA_RAW_TRAIL_TOPIC}" "${KAFKA_RAW_WAF_TOPIC}" "${KAFKA_RAW_JUICE_TOPIC}" "${KAFKA_NORMALIZED_TOPIC}" "${KAFKA_ALERTS_TOPIC}" "${KAFKA_DLQ_PRE_TOPIC}" "${KAFKA_DLQ_POST_TOPIC}"; do
    "$RUNTIME" exec nifi-kafka /opt/kafka/bin/kafka-topics.sh \
      --bootstrap-server localhost:9092 --create --if-not-exists \
      --topic "$t" --partitions 3 --replication-factor 1 \
      --config retention.ms=86400000 >/dev/null 2>&1 || true
  done
}

push_with_login() {
  local full_image="$1"
  if ! "$RUNTIME" push "$full_image"; then
    echo "[WARN] Docker Hub 인증이 필요합니다. 로그인 후 다시 푸시합니다."
    "$RUNTIME" login
    "$RUNTIME" push "$full_image"
  fi
}

usage() {
  cat << USAGE
사용법: ./dev-ctl.sh <명령> [인자]  (현재 감지된 런타임: ${RUNTIME})

  infra-up                           개발용 필수 5종(ES, PG, Redis, Kafka, Control-Plane) + 토픽 7종 기동
  infra-down                         개발용 필수 5종 컨테이너 중지 및 정리
  infra-ps                           컨테이너 상태 및 메모리 점유 확인
  dev-full                           필수 5종 기동 + 오프라인 샘플 로그 적재 + Vite 개발 서버 실행
  dev                                로컬 Vite 개발 서버 실행 (localhost:5173 -> Control-Plane :8080)
  build                              로컬 npm run build (dist/ 생성 검증)
  publish [hub_id] [tag]             프론트엔드 이미지 빌드 후 Docker Hub 푸시 (기본: ${DEFAULT_HUB_USER}/${FRONT_IMAGE_NAME}:${DEFAULT_TAG})
  publish-backend [hub_id] [tag]     백엔드(Spring) 이미지 빌드 후 Docker Hub 푸시 (기본: ${DEFAULT_HUB_USER}/${BACK_IMAGE_NAME}:${DEFAULT_TAG})
  publish-all [hub_id] [tag]         프론트 + 백엔드 :dev 이미지 일괄 빌드 및 Docker Hub 푸시
  apply-nifi [hub_id] [tag]          modern-nifi/.env 의 FRONTEND_IMAGE 갱신 후 pull & 재기동
USAGE
}

cmd="${1:-}"
case "$cmd" in
  infra-up)
    bootstrap_env
    cd "$DEV_DIR"

    for extra in nifi-collector nifi-spark-master nifi-spark-worker nifi-kibana nifi-grafana nifi-waf-gateway nifi-waf-log-shipper nifi-data-fluent-bit nifi-frontend; do
      if "$RUNTIME" ps -q --filter "name=^${extra}$" | grep -q .; then
        echo "경량화를 위해 불필요 컨테이너 중지: ${extra}"
        "$RUNTIME" stop "${extra}" >/dev/null 2>&1 || true
      fi
    done

    echo "=== 개발용 필수 5종 컨테이너 기동 (${RUNTIME} compose) ==="
    dc -f nerdctl-compose.dev.yml up -d
    ensure_topics

    echo "=== Control-Plane(:8080) 헬스체크 대기 중 ==="
    for i in $(seq 1 30); do
      if curl -sf http://localhost:8080/actuator/health >/dev/null 2>&1; then
        echo "Control-Plane UP! (http://localhost:8080)"
        break
      fi
      sleep 2
    done
    dc -f nerdctl-compose.dev.yml ps
    ;;

  infra-down)
    bootstrap_env
    cd "$DEV_DIR"
    dc -f nerdctl-compose.dev.yml down
    ;;

  infra-ps)
    bootstrap_env
    cd "$DEV_DIR"
    dc -f nerdctl-compose.dev.yml ps
    "$RUNTIME" stats --no-stream nifi-control-plane nifi-elasticsearch nifi-postgres nifi-kafka nifi-redis 2>/dev/null || true
    ;;

  dev-full)
    "$0" infra-up
    if [ -x "${DEV_DIR}/seed_mock_logs.sh" ]; then
      AWS_OFFLINE=1 "${DEV_DIR}/seed_mock_logs.sh" seed
    fi
    "$0" dev
    ;;

  backend-dev)
    bootstrap_env
    cd "$DEV_DIR"
    dc -f nerdctl-compose.dev.yml up -d elasticsearch postgres redis kafka
    ensure_topics
    "$RUNTIME" stop nifi-control-plane >/dev/null 2>&1 || true
    echo "=== 백엔드(Spring Boot) 로컬 개발 서버 시작 (localhost:8080) ==="
    cd "$DEV_DIR/backend-spring"
    SPRING_DATASOURCE_URL="jdbc:postgresql://localhost:5432/${POSTGRES_DB}" \
    SPRING_DATASOURCE_USERNAME="${POSTGRES_USER}" \
    SPRING_DATASOURCE_PASSWORD="${POSTGRES_PASSWORD}" \
    SPRING_DATA_REDIS_HOST="localhost" \
    OPENSEARCH_URL="http://localhost:9200" \
    KAFKA_BOOTSTRAP_SERVERS="localhost:9092" \
    JWT_SECRET="${JWT_SECRET}" \
    ./gradlew bootRun
    ;;

  dev)
    cd "$DEV_DIR"
    [ -d node_modules ] || npm install
    echo "=== Vite 개발 서버 시작 (API 프록시: http://localhost:8080) ==="
    npx vite --host 0.0.0.0 --port 5173
    ;;

  build)
    cd "$DEV_DIR"
    [ -d node_modules ] || npm install
    npm run build
    echo "=== dist/ 빌드 완료 ($(du -sh dist | cut -f1)) ==="
    ;;

  publish)
    HUB_USER="${2:-$DEFAULT_HUB_USER}"
    TAG="${3:-$DEFAULT_TAG}"
    FULL_IMAGE="${HUB_USER}/${FRONT_IMAGE_NAME}:${TAG}"

    cd "$DEV_DIR"
    echo "=== [1/3] 로컬 dist/ 사전 빌드 검증 ==="
    [ -d node_modules ] || npm install
    npm run build

    echo "=== [2/3] 프론트엔드 이미지 빌드: ${FULL_IMAGE} ==="
    "$RUNTIME" build -t "${FULL_IMAGE}" .

    echo "=== [3/3] Docker Hub 푸시: ${FULL_IMAGE} ==="
    push_with_login "${FULL_IMAGE}"
    echo "완료: ${FULL_IMAGE}"
    ;;

  publish-backend)
    HUB_USER="${2:-$DEFAULT_HUB_USER}"
    TAG="${3:-$DEFAULT_TAG}"
    FULL_IMAGE="${HUB_USER}/${BACK_IMAGE_NAME}:${TAG}"

    cd "$DEV_DIR/backend-spring"
    echo "=== [1/2] 백엔드(Spring) 이미지 빌드: ${FULL_IMAGE} ==="
    "$RUNTIME" build -t "${FULL_IMAGE}" .

    echo "=== [2/2] Docker Hub 푸시: ${FULL_IMAGE} ==="
    push_with_login "${FULL_IMAGE}"
    echo "완료: ${FULL_IMAGE}"
    ;;

  publish-all)
    HUB_USER="${2:-$DEFAULT_HUB_USER}"
    TAG="${3:-$DEFAULT_TAG}"
    "$0" publish "${HUB_USER}" "${TAG}"
    "$0" publish-backend "${HUB_USER}" "${TAG}"
    ;;

  apply-ssot)
      HUB_USER="${2:-$DEFAULT_HUB_USER}"
      TAG="${3:-$DEFAULT_TAG}"
      FULL_IMAGE="${HUB_USER}/${FRONT_IMAGE_NAME}:${TAG}"
      SSOT_GLOBAL_ENV="${REPO_ROOT}/SSOT/env/global.env"

      echo "=== [1/2] SSOT/env/global.env 의 FRONTEND_IMAGE 갱신 ==="
      if [ -f "${SSOT_GLOBAL_ENV}" ]; then
        python3 - "${SSOT_GLOBAL_ENV}" "${FULL_IMAGE}" <<'PY'
import sys
from pathlib import Path
p, img = Path(sys.argv[1]), sys.argv[2]
lines = p.read_text(encoding="utf-8").splitlines()
out, found = [], False
for l in lines:
if l.startswith("FRONTEND_IMAGE="):
out.append(f"FRONTEND_IMAGE={img}")
found = True
else:
out.append(l)
if not found:
out.append(f"FRONTEND_IMAGE={img}")
p.write_text("\n".join(out) + "\n", encoding="utf-8")
PY
else
        echo "오류: ${SSOT_GLOBAL_ENV} 파일을 찾을 수 없습니다."
        exit 1
      fi

      echo "=== [2/2] 다음 단계 (운영 스택 modern-nifi에서 직접 실행) ==="
      echo "  python3 ../../SSOT/scripts/sync_ssot.py --target local"
      echo "  ./nifi-ctl.sh up"
      ;;
esac
