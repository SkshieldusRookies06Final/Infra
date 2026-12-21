#!/usr/bin/env bash
set -euo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-zerolog-eks}"
AWS_REGION="${AWS_REGION:-ap-northeast-2}"
FAIL=0

check_zero() {
  local label="$1"
  local count="$2"
  if [[ "${count}" == "0" || -z "${count}" ]]; then
    echo "[OK]   ${label}: 0"
  else
    echo "[FAIL] ${label}: ${count}"
    FAIL=1
  fi
}

EKS_CNT="$(aws eks list-clusters --region "${AWS_REGION}" \
  --query "length(clusters[?@=='${CLUSTER_NAME}'])" --output text)"
ELB_CNT="$(aws elbv2 describe-load-balancers --region "${AWS_REGION}" \
  --query "length(LoadBalancers[?contains(LoadBalancerName, '${CLUSTER_NAME}') || contains(LoadBalancerName, 'k8s-zerolog')])" --output text)"
EC2_CNT="$(aws ec2 describe-instances --region "${AWS_REGION}" \
  --filters "Name=tag:kubernetes.io/cluster/${CLUSTER_NAME},Values=owned,shared" \
            "Name=instance-state-name,Values=pending,running,stopping,stopped" \
  --query "length(Reservations[].Instances[])" --output text)"
VPC_CNT="$(aws ec2 describe-vpcs --region "${AWS_REGION}" \
  --filters "Name=tag:Name,Values=${CLUSTER_NAME}-vpc" \
  --query "length(Vpcs)" --output text)"
EBS_CNT="$(aws ec2 describe-volumes --region "${AWS_REGION}" \
  --filters "Name=status,Values=available" \
  --query "length(Volumes[?Tags[?Key=='kubernetes.io/cluster/${CLUSTER_NAME}']])" --output text)"

check_zero "EKS Cluster (${CLUSTER_NAME})" "${EKS_CNT}"
check_zero "ELBv2 (ALB/NLB)" "${ELB_CNT}"
check_zero "EC2 Worker Nodes" "${EC2_CNT}"
check_zero "VPC (${CLUSTER_NAME}-vpc)" "${VPC_CNT}"
check_zero "Available EBS Volumes" "${EBS_CNT}"

if [[ "${FAIL}" -ne 0 ]]; then
  echo "→ 잔존 리소스 존재. 확인 후 수동 정리 필요."
  exit 1
fi
echo "→ 모든 ${CLUSTER_NAME} 과금 리소스 소멸 확인 완료 (0건)."
