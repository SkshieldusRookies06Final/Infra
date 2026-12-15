#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
ENV_FILE="${ROOT_DIR}/.env"
ACTION="${1:-status}"

if [ ! -f "${ENV_FILE}" ]; then
  echo "[ERROR] ${ENV_FILE} 파일이 없습니다. .env.example을 복사해 값을 설정하세요." >&2
  exit 1
fi

set -a
source "${ENV_FILE}"
set +a

SECRET_KEY="${REDMINE_SECRET_KEY_BASE:-$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')}"

case "${ACTION}" in
  up)
    kubectl create namespace redmine --dry-run=client -o yaml | kubectl apply -f -
    kubectl create secret generic redmine-secrets -n redmine \
      --from-literal=POSTGRES_DB="${POSTGRES_DB}" \
      --from-literal=POSTGRES_USER="${POSTGRES_USER}" \
      --from-literal=POSTGRES_PASSWORD="${POSTGRES_PASSWORD}" \
      --from-literal=REDMINE_SECRET_KEY_BASE="${SECRET_KEY}" \
      --dry-run=client -o yaml | kubectl apply -f -

    # 로컬 K3s 환경에서 gp3 StorageClass가 없으면 local-path로 자동 치환
    if kubectl get storageclass local-path >/dev/null 2>&1 && ! kubectl get storageclass gp3 >/dev/null 2>&1; then
      awk '/^---$/{doc++} doc>0{print}' "${SCRIPT_DIR}/01-postgres.yaml" | sed 's/storageClassName: gp3/storageClassName: local-path/g' | kubectl apply -f -
      sed 's/storageClassName: gp3/storageClassName: local-path/g' "${SCRIPT_DIR}/02-redmine.yaml" | kubectl apply -f -
    else
      kubectl apply -f "${SCRIPT_DIR}/01-postgres.yaml"
      kubectl apply -f "${SCRIPT_DIR}/02-redmine.yaml"
    fi

    kubectl rollout status deployment/postgres -n redmine --timeout=180s
    kubectl rollout status deployment/redmine -n redmine --timeout=300s
    ;;
  down)
    kubectl delete -f "${SCRIPT_DIR}/02-redmine.yaml" --ignore-not-found
    kubectl delete -f "${SCRIPT_DIR}/01-postgres.yaml" --ignore-not-found
    ;;
  status)
    kubectl get nodes -o wide
    kubectl get pvc,pods,svc -n redmine
    ;;
  *)
    echo "Usage: $0 {up|down|status}" >&2
    exit 1
    ;;
esac
