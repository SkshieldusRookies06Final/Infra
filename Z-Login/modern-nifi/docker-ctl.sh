#!/usr/bin/env bash
set -euo pipefail

DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd "$DIR/../.." && pwd)

preflight_check() {
  echo "[Preflight 1/4] Checking Docker Engine & Compose v2..."
  if ! docker info >/dev/null 2>&1; then
    echo "[ERROR] Docker 데몬이 실행 중이지 않습니다. Docker Desktop 또는 WSL2 dockerd를 먼저 시작하세요."
    exit 1
  fi
  if ! docker compose version >/dev/null 2>&1; then
    echo "[ERROR] 'docker compose' v2 플러그인이 필요합니다."
    exit 1
  fi

  echo "[Preflight 2/4] Syncing .env & .env.secrets from SSOT..."
  python3 - "$DIR/.env" "$REPO_ROOT/SSOT/env/global.env" "$REPO_ROOT/SSOT/env/local.override.env" <<'PY'
import sys
from pathlib import Path

t_path = Path(sys.argv[1])
sources = [t_path, Path(sys.argv[2]), Path(sys.argv[3])]
defaults = {
    "CONTROL_PLANE_PORT": "8080",
    "NIFI_WEB_PORT": "8090",
    "NIFI_LISTEN_PORT": "8889",
    "NIFI_WEB_PROXY_HOST": "localhost:8090,127.0.0.1:8090",
}
m, order = {}, []
for p in sources:
    if not p.exists():
        continue
    for line in p.read_text(encoding="utf-8").splitlines():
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

t_path.write_text("\n".join(f"{k}={m[k]}" for k in order) + "\n", encoding="utf-8")
PY

  if [ ! -f "$DIR/.env.secrets" ]; then
    if [ -f "$REPO_ROOT/SSOT/env/secrets.env.example" ]; then
      cp "$REPO_ROOT/SSOT/env/secrets.env.example" "$DIR/.env.secrets"
      echo "[Init] Created $DIR/.env.secrets from SSOT/env/secrets.env.example"
    else
      echo "[ERROR] $DIR/.env.secrets 파일이 없습니다."
      exit 1
    fi
  fi

  set -a
  source "$DIR/.env"
  source "$DIR/.env.secrets"
  set +a

  echo "[Preflight 3/4] Checking Docker Hub access & required :dev images..."
  for img in "${CONTROL_PLANE_IMAGE}" "${FRONTEND_IMAGE}"; do
    if ! docker image inspect "$img" >/dev/null 2>&1; then
      if ! docker pull "$img" >/dev/null 2>&1; then
        echo "[WARN] '$img' Pull 실패 — Docker Hub 로그인(docker login)이 필요합니다."
        docker login
        docker pull "$img"
      fi
    fi
  done

  echo "[Preflight 4/4] Environment & images verified."
}

preflight_check

MERGED_ENV=$(mktemp /tmp/zerolog-docker-env.XXXXXX)
trap 'rm -f "$MERGED_ENV"' EXIT
cat "$DIR/.env" "$DIR/.env.secrets" > "$MERGED_ENV"

dc() {
  docker compose --env-file "$MERGED_ENV" "$@"
}

create_topics() {
  echo "[Kafka] Ensuring 8 G-01 topics..."
  for t in "${KAFKA_RAW_TRAIL_TOPIC}" "${KAFKA_RAW_WAF_TOPIC}" "${KAFKA_RAW_JUICE_TOPIC}" "${KAFKA_NORMALIZED_TOPIC}" "${KAFKA_ALERTS_TOPIC}" "${KAFKA_DLQ_PRE_TOPIC}" "${KAFKA_DLQ_POST_TOPIC}" "${KAFKA_RULES_CHANGED_TOPIC:-rules.changed}"; do
    docker exec nifi-kafka /opt/kafka/bin/kafka-topics.sh \
      --bootstrap-server localhost:9092 --create --if-not-exists \
      --topic "$t" --partitions 3 --replication-factor 1 \
      --config retention.ms=86400000 >/dev/null 2>&1 || true
  done
}

sync_flow() {
  NIFI_WEB_PORT="${NIFI_WEB_PORT:-8090}" bash "$DIR/nifi-ctl.sh" sync-flow
}

case "${1:-}" in
  preflight)
    echo "[OK] All prerequisites passed."
    ;;
  up)
    docker network inspect zerolog-nifi-net >/dev/null 2>&1 || docker network create zerolog-nifi-net
    echo "[1/3] Starting data tier..."
    dc -f "$DIR/data/nerdctl-compose.yml" up -d
    sleep 15
    create_topics
    echo "[2/3] Starting app tier (NiFi, Spark, Control-Plane)..."
    dc -f "$DIR/app/nerdctl-compose.yml" up -d
    echo "[3/3] Starting dmz tier (WAF, Frontend, Grafana, Fluent-Bit)..."
    dc -f "$DIR/dmz/nerdctl-compose.yml" up -d
    sync_flow
    ;;
  up-lite)
    docker network inspect zerolog-nifi-net >/dev/null 2>&1 || docker network create zerolog-nifi-net
    dc -f "$DIR/data/nerdctl-compose.yml" up -d
    sleep 15
    create_topics
    dc -f "$DIR/app/nerdctl-compose.yml" up -d
    sync_flow
    ;;
  restart-agent)
    dc -f "$DIR/data/nerdctl-compose.yml" up -d --force-recreate fluent-bit
    dc -f "$DIR/dmz/nerdctl-compose.yml" up -d --force-recreate waf-log-shipper
    ;;
  sync-flow)
    sync_flow
    ;;
  down)
    dc -f "$DIR/dmz/nerdctl-compose.yml" down 2>/dev/null || true
    dc -f "$DIR/app/nerdctl-compose.yml" down 2>/dev/null || true
    dc -f "$DIR/data/nerdctl-compose.yml" down 2>/dev/null || true
    docker network rm zerolog-nifi-net 2>/dev/null || true
    ;;
  *)
    echo "Usage: $0 {preflight|up|up-lite|restart-agent|sync-flow|down}"
    exit 1
    ;;
esac
