#!/usr/bin/env bash
# AWS Load Balancer Controller 3.6.3 설치 — G-03 [로드밸런서와 인증서]
#   권한은 IRSA가 아니라 노드 역할(terraform/daily/iam_node.tf, 2026-12-28 결정).
#   그래서 서비스 계정에 역할 주석을 달지 않는다. 노드 hop limit 2라 파드가 IMDS로 노드 역할을 받는다.
#   차트 3.6.3 = 앱 v3.6.3 (eks-charts index, 2026-12-15 게시).
#
# 쓰는 법: ./install_lbc.sh  (TF_DIR 기본값: 인프라_배포/terraform/daily)
set -euo pipefail

TF_DIR="${TF_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../terraform/daily" && pwd)}"   # 기본: 인프라_배포/terraform/daily
CLUSTER_NAME="$(terraform -chdir="${TF_DIR}" output -raw cluster_name)"
VPC_ID="$(terraform -chdir="${TF_DIR}" output -raw control_vpc_id)"
REGION="${AWS_REGION:-ap-northeast-2}"
CHART_VERSION="3.6.3"

helm repo add eks https://aws.github.io/eks-charts >/dev/null 2>&1 || true
helm repo update eks >/dev/null

helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller \
  -n kube-system \
  --version "${CHART_VERSION}" \
  --set clusterName="${CLUSTER_NAME}" \
  --set region="${REGION}" \
  --set vpcId="${VPC_ID}" \
  --set replicaCount=2 \
  --set resources.requests.cpu=100m \
  --set resources.requests.memory=128Mi \
  --set resources.limits.memory=256Mi \
  --wait --timeout 5m

kubectl -n kube-system rollout status deploy/aws-load-balancer-controller --timeout=3m
echo "[완료] LB 컨트롤러 ${CHART_VERSION} (cluster=${CLUSTER_NAME}, vpc=${VPC_ID})"
