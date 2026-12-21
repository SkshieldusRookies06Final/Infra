#!/usr/bin/env bash
set -euo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-zerolog-eks}"
AWS_REGION="${AWS_REGION:-ap-northeast-2}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ONKS_DIR="${SCRIPT_DIR}/../.."

aws eks update-kubeconfig --region "${AWS_REGION}" --name "${CLUSTER_NAME}"

helm repo add eks https://aws.github.io/eks-charts
helm repo update

helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller \
  -n kube-system \
  --set clusterName="${CLUSTER_NAME}" \
  --set region="${AWS_REGION}"

kubectl apply -f "${ONKS_DIR}/k8s/storage/gp3-sc.yaml"
kubectl apply -f "${ONKS_DIR}/k8s/kafka/kafka-kraft-nlb.yaml"
kubectl apply -f "${ONKS_DIR}/k8s/nifi/nifi-deployment.yaml"
