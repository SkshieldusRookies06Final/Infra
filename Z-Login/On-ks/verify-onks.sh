#!/usr/bin/env bash
set -euo pipefail

ONKS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${ONKS_DIR}/../.." && pwd)"
SOC_DIR="${ONKS_DIR}/aws-k3s-soc"

bash "${ONKS_DIR}/onks-ctl.sh" sync-ssot >/dev/null

set -a
source "${ONKS_DIR}/.env"
[ -f "${ONKS_DIR}/.env.secrets" ] && source "${ONKS_DIR}/.env.secrets"
set +a

echo "=== 0. On-ks SSOT Target Configuration (k3s) ==="
echo "- Frontend Image : ${FRONTEND_IMAGE}"
echo "- Backend Image  : ${CONTROL_PLANE_IMAGE}"
echo "- K3s Endpoints  : ES=${ES_URL} | Kafka=${KAFKA_BOOTSTRAP_SERVERS} | PG=${POSTGRES_HOST}"
echo "- AWS_OFFLINE    : ${AWS_OFFLINE:-1}"

echo -e "\n=== 1. G-01 7 Kafka Topics & CEF Contract Verification ==="
IFS=',' read -ra TOPICS <<< "${ZEROLOG_KAFKA_TOPICS}"
echo "Configured Topics (${#TOPICS[@]}): ${ZEROLOG_KAFKA_TOPICS}"
[ "${#TOPICS[@]}" -eq 7 ] || { echo "[FAIL] Expected 7 Kafka topics"; exit 1; }
[ -f "${REPO_ROOT}/SSOT/contracts/cef-contract.json" ] && echo "[OK] SSOT CEF contract present." || { echo "[FAIL] Missing SSOT CEF contract"; exit 1; }

echo -e "\n=== 2. K8s Manifest & Generated SSOT ConfigMap Validation ==="
for f in "${SOC_DIR}/k8s/zerolog-k3s-stack.yaml" "${SOC_DIR}/k8s/zz-ssot-env.generated.yaml"; do
  [ -s "$f" ] && echo "[OK] Manifest exists: ${f#"${REPO_ROOT}/"}" || { echo "[FAIL] Missing or empty manifest: ${f#"${REPO_ROOT}/"}"; exit 1; }
done
if command -v kubectl >/dev/null 2>&1 && kubectl cluster-info >/dev/null 2>&1; then
  kubectl apply --dry-run=client -f "${SOC_DIR}/k8s/zerolog-k3s-stack.yaml"
  kubectl apply --dry-run=client -f "${SOC_DIR}/k8s/zz-ssot-env.generated.yaml"
else
  echo "[OK] Offline mode (no live K3s API) — skipped kubectl cluster dry-run without AWS error."
fi

echo -e "\n=== 3. Live K3s Cluster & Health Check (if active) ==="
if command -v kubectl >/dev/null 2>&1 && kubectl cluster-info >/dev/null 2>&1; then
  kubectl -n zerolog get pods,svc
  curl -sf http://127.0.0.1:30080/healthz && echo "Frontend NodePort(30080) healthz: OK" || true
else
  echo "[SKIP-OFFLINE] Live K3s cluster not started (AWS_OFFLINE=${AWS_OFFLINE:-1})."
fi
