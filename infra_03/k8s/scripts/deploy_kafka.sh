#!/usr/bin/env bash
# 매일 아침 Kafka를 올린다 — G-03 [주소가 정해지는 순서]
#
# 순서가 중요하다. 브로커의 알림 주소에 NLB 주소가 들어가야 하는데, 그 주소는 NLB가 생긴 뒤에야 나온다.
#   1) 네임스페이스 · gp3 StorageClass
#   2) 인증서 시크릿 (보관해 둔 kafka-certs 폴더에서)
#   3) 수집 NLB 서비스 (그날의 관제 대상 EC2 주소만 허용)
#   4) NLB 주소가 나올 때까지 기다림 → ConfigMap kafka-collect-endpoint
#   5) 브로커 셋
#   6) 토픽 여덟
#
# 쓰는 법 (테라폼 apply · LB 컨트롤러 설치 · kubeconfig 연결 뒤):
#   CERT_DIR=~/drive/kafka-certs ./deploy_kafka.sh
#   또는 TARGET_EC2_IP=1.2.3.4 CERT_DIR=... ./deploy_kafka.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
K8S_DIR="${SCRIPT_DIR}/../kafka"
NS="zerolog-data"
CERT_DIR="${CERT_DIR:?CERT_DIR 에 make_kafka_certs.sh 로 만든 폴더를 준다}"

for f in kafka.keystore.p12 keystore-password.txt; do
  [ -f "${CERT_DIR}/${f}" ] || { echo "[중단] ${CERT_DIR}/${f} 가 없다"; exit 2; }
done

if [ -z "${TARGET_EC2_IP:-}" ]; then
  TF_DIR="${TF_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../terraform/daily" && pwd)}"   # 기본: 인프라_배포/terraform/daily
  TARGET_EC2_IP="$(terraform -chdir="${TF_DIR}" output -raw target_ec2_public_ip)"
fi
[[ "${TARGET_EC2_IP}" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "[중단] IP 형식이 아니다: ${TARGET_EC2_IP}"; exit 2; }

echo "=== [1/6] 네임스페이스 · StorageClass"
kubectl apply -f "${K8S_DIR}/00-gp3-storageclass.yaml" -f "${K8S_DIR}/01-namespace.yaml"

echo "=== [2/6] 인증서 시크릿 kafka-tls"
kubectl -n "${NS}" create secret generic kafka-tls \
  --from-file=kafka.keystore.p12="${CERT_DIR}/kafka.keystore.p12" \
  --from-file=keystore-password="${CERT_DIR}/keystore-password.txt" \
  --dry-run=client -o yaml | kubectl apply -f -

echo "=== [3/6] 수집 NLB (허용 주소 ${TARGET_EC2_IP}/32)"
sed "s|\${TARGET_EC2_IP}|${TARGET_EC2_IP}|g" "${K8S_DIR}/02-collect-nlb-service.yaml" | kubectl apply -f -

echo "=== [4/6] NLB 주소 기다림 (최대 5분)"
HOST=""
for _ in $(seq 1 60); do
  HOST="$(kubectl -n "${NS}" get svc kafka-collect-nlb -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)"
  [ -n "${HOST}" ] && break
  sleep 5
done
[ -n "${HOST}" ] || { echo "[중단] NLB 주소가 안 나온다 — kubectl -n kube-system logs deploy/aws-load-balancer-controller 확인"; exit 1; }
echo "  NLB: ${HOST}"
kubectl -n "${NS}" create configmap kafka-collect-endpoint --from-literal=host="${HOST}" \
  --dry-run=client -o yaml | kubectl apply -f -

echo "=== [5/6] 브로커 셋"
# 클러스터를 매일 새로 만들므로 브로커는 늘 그날의 NLB 주소로 처음 뜬다.
# (클러스터를 지우지 않고 NLB만 다시 만든 날은 rollout restart statefulset/kafka 로 다시 띄운다)
kubectl apply -f "${K8S_DIR}/03-kafka-statefulset.yaml"
kubectl -n "${NS}" rollout status statefulset/kafka --timeout=10m

echo "=== [6/6] 토픽 여덟"
kubectl -n "${NS}" delete job kafka-create-topics --ignore-not-found
kubectl apply -f "${K8S_DIR}/04-create-topics-job.yaml"
kubectl -n "${NS}" wait --for=condition=complete job/kafka-create-topics --timeout=10m
kubectl -n "${NS}" logs job/kafka-create-topics | tail -8

echo ""
echo "=== 완료 — 보내는 쪽(관제 대상 EC2)에 넣을 값"
echo "bootstrap.servers = ${HOST}:5140,${HOST}:5141,${HOST}:5142"
echo "security.protocol = SSL · ssl.ca.location = kafka-ca.pem · 주소 이름 검사 끔"
echo "안쪽 클라이언트(NiFi · Spark · 알림 서비스): kafka.${NS}.svc.cluster.local:9092 (평문)"
