#!/usr/bin/env bash
set -euo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-zerolog-eks}"
AWS_REGION="${AWS_REGION:-ap-northeast-2}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="${SCRIPT_DIR}/../../terraform"

echo "[1/4] ALB Ingress 선행 삭제"
kubectl delete ingress zerolog-alb -n zerolog-app --ignore-not-found=true

echo "[2/4] NLB LoadBalancer Service 선행 삭제"
kubectl delete svc kafka-0-nlb -n zerolog-data --ignore-not-found=true

echo "[3/4] AWS ELBv2 정리 대기 (최대 180초)"
for i in $(seq 1 18); do
  COUNT="$(aws elbv2 describe-load-balancers --region "${AWS_REGION}" \
    --query "length(LoadBalancers[?contains(LoadBalancerName, '${CLUSTER_NAME}') || contains(LoadBalancerName, 'k8s-zerolog')])" \
    --output text 2>/dev/null || echo "0")"
  if [[ "${COUNT}" == "0" ]]; then
    echo "  -> ELBv2 정리 완료"
    break
  fi
  echo "  -> 대기 중 (${i}/18): 잔존 ${COUNT}건"
  sleep 10
done

echo "[4/4] Terraform destroy 실행"
cd "${TF_DIR}"
terraform destroy -auto-approve
