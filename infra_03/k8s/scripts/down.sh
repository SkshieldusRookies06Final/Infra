#!/usr/bin/env bash
# 저녁 종료 (17:20) — 아키텍처 v7 ⑪ · G-03 [종료 순서] · G-03 T-004
#   기존 Z-Login/On-ks/scripts/teardown/teardown_eks.sh 순서를 따른다.
#
#   0) 백업 — 실패하면 여기서 멈춘다. 지우기 전에 데이터가 S3에 있어야 한다
#      a) Redmine: Redmine_AWS_전달/scripts/redmine/redmine.sh down (DB 덤프 · 첨부 → s3://백업버킷/redmine/, 그 뒤 네임스페이스 삭제)
#      b) 관제 데이터: G-10 백업 스크립트(BACKUP_SCRIPT)
#   1) Ingress · LoadBalancer 서비스를 먼저 지운다
#      → LB 컨트롤러가 만든 ALB · NLB · 보안 그룹은 Terraform이 모른다. 먼저 안 지우면 남아서 과금되고 VPC 삭제도 막힌다
#   2) 로드밸런서가 실제로 사라질 때까지 기다린다
#   3) terraform destroy (terraform/daily — 상시 폴더는 건드리지 않는다)
#   4) 남은 과금 자원이 0인지 확인한다
#
# 쓰는 법: [BACKUP_SCRIPT=...] [REDMINE=0] ./down.sh
#   REDMINE=1(기본)  redmine 네임스페이스가 있으면 백업하고 지운다. 백업이 실패하면 멈춘다
#   REDMINE=0        Redmine을 백업하지 않는다(Redmine 데이터가 사라진다)
#   REDMINE_DIR      기본: 코드레포/Redmine_AWS_전달
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="${TF_DIR:-$(cd "${HERE}/../../terraform/daily" && pwd)}"   # 기본: 인프라_배포/terraform/daily
REGION="${AWS_REGION:-ap-northeast-2}"
CLUSTER_NAME="$(terraform -chdir="${TF_DIR}" output -raw cluster_name 2>/dev/null || echo zerolog-eks)"
VPC_ID="$(terraform -chdir="${TF_DIR}" output -raw control_vpc_id 2>/dev/null || true)"
REDMINE="${REDMINE:-1}"
REDMINE_DIR="${REDMINE_DIR:-$(cd "${HERE}/../../.." && pwd)/Redmine_AWS_전달}"

# 백업 스크립트들도 클러스터에 붙어야 하므로 맨 앞에서 연결한다
aws eks update-kubeconfig --region "${REGION}" --name "${CLUSTER_NAME}" >/dev/null

echo "=== [0/4] 백업 — Redmine"
if [ "${REDMINE}" = "0" ]; then
  echo "  REDMINE=0 — Redmine을 백업하지 않는다(Redmine 데이터가 사라진다)"
elif ! kubectl get namespace redmine >/dev/null 2>&1; then
  echo "  redmine 네임스페이스가 없다 — 건너뛴다"
elif [ ! -f "${REDMINE_DIR}/scripts/redmine/redmine.sh" ]; then
  echo "[중단] Redmine이 떠 있는데 ${REDMINE_DIR}/scripts/redmine/redmine.sh 가 없다. REDMINE_DIR 을 주거나, 버려도 되면 REDMINE=0"
  exit 1
else
  # 로드밸런서 없이(12/23 결정) 덤프 · 첨부를 S3에 올리고 latest.txt를 바꾼 뒤 네임스페이스를 지운다
  env -u CERT_ARN -u ALLOW_CIDRS -u BACKUP_ROLE_ARN \
    bash "${REDMINE_DIR}/scripts/redmine/redmine.sh" down --yes \
    || { echo "[중단] Redmine 백업 실패 — 환경을 지우지 않는다"; exit 1; }
fi

echo "=== [0/4] 백업 — 관제 데이터(G-10)"
if [ -n "${BACKUP_SCRIPT:-}" ]; then
  bash "${BACKUP_SCRIPT}" || { echo "[중단] 백업 실패 — 환경을 지우지 않는다(G-10)"; exit 1; }
elif [ "${SKIP_BACKUP:-0}" = "1" ]; then
  echo "  SKIP_BACKUP=1 — 관제 데이터 백업 없이 지운다(관제 PostgreSQL · ES 데이터가 사라진다. Redmine은 위에서 따로 백업했다)"
else
  echo "[중단] BACKUP_SCRIPT 가 없다. 백업 없이 지우려면 SKIP_BACKUP=1 을 준다."
  echo "       (G-10: infra feature/G-10-daily-cycle 의 scripts/backup/02_backup_before_teardown.sh)"
  exit 1
fi

echo "=== [1/4] Ingress · LoadBalancer 서비스 삭제"
kubectl delete ingress --all --all-namespaces --ignore-not-found --timeout=180s
kubectl get svc -A -o jsonpath='{range .items[?(@.spec.type=="LoadBalancer")]}{.metadata.namespace}{" "}{.metadata.name}{"\n"}{end}' |
  while read -r ns name; do
    [ -n "${name}" ] && kubectl -n "${ns}" delete svc "${name}" --timeout=180s
  done

echo "=== [2/4] 로드밸런서가 사라질 때까지 기다림 (최대 5분)"
if [ -n "${VPC_ID}" ]; then
  for i in $(seq 1 30); do
    n="$(aws elbv2 describe-load-balancers --region "${REGION}" \
      --query "length(LoadBalancers[?VpcId=='${VPC_ID}'])" --output text)"
    [ "${n}" = "0" ] && { echo "  관제 VPC의 로드밸런서 0"; break; }
    echo "  남은 로드밸런서 ${n} (${i}/30)"; sleep 10
  done
  [ "${n}" = "0" ] || { echo "[중단] 로드밸런서가 남아 있다 — 콘솔에서 확인"; exit 1; }
fi

echo "=== [2.5/4] 볼륨(PVC) 삭제 — 클러스터가 살아 있을 때 지워야 EBS가 같이 지워진다"
# StatefulSet을 먼저 지워 파드가 볼륨을 놓게 한 뒤 PVC를 지운다(gp3 reclaimPolicy=Delete)
kubectl delete statefulset --all -n zerolog-data --ignore-not-found --timeout=180s
kubectl get ns -o name | grep -E "zerolog|redmine" | while read -r ns; do
  kubectl delete pvc --all -n "${ns##*/}" --ignore-not-found --timeout=180s
done
for i in $(seq 1 30); do
  n="$(kubectl get pv --no-headers 2>/dev/null | wc -l | tr -d ' ')"
  [ "${n}" = "0" ] && { echo "  PV 0"; break; }
  echo "  남은 PV ${n} (${i}/30)"; sleep 10
done

echo "=== [3/4] terraform destroy"
terraform -chdir="${TF_DIR}" destroy -auto-approve

echo "=== [4/4] 남은 과금 자원 확인"
fail=0
chk() { if [ "$2" = "0" ]; then echo "  [OK]   $1: 0"; else echo "  [남음] $1: $2"; fail=1; fi; }
chk "EKS 클러스터" "$(aws eks list-clusters --region "${REGION}" --query "length(clusters[?@=='${CLUSTER_NAME}'])" --output text)"
chk "실행 중 EC2(Project=zerolog-soc)" "$(aws ec2 describe-instances --region "${REGION}" \
  --filters Name=tag:Project,Values=zerolog-soc Name=instance-state-name,Values=pending,running,stopping,stopped \
  --query 'length(Reservations[].Instances[])' --output text)"
chk "ALB · NLB(zerolog · k8s)" "$(aws elbv2 describe-load-balancers --region "${REGION}" \
  --query "length(LoadBalancers[?contains(LoadBalancerName,'zerolog') || starts_with(LoadBalancerName,'k8s-')])" --output text)"
chk "붙지 않은 EBS(클러스터 태그)" "$(aws ec2 describe-volumes --region "${REGION}" --filters Name=status,Values=available \
  "Name=tag-key,Values=kubernetes.io/cluster/${CLUSTER_NAME}" --query 'length(Volumes)' --output text)"
[ "${fail}" = "0" ] && echo "→ 과금 자원 0 (상시: ACM 인증서 · ECR · 백업 버킷 · tfstate 버킷은 남긴다)" || { echo "→ 남은 자원이 있다"; exit 1; }
