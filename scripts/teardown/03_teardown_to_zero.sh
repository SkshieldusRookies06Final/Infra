#!/usr/bin/env bash
set -euo pipefail

REGION="${AWS_REGION:-ap-northeast-2}"
BACKUP_BUCKET="${BACKUP_BUCKET:-zerolog-backup-ap-northeast-2}"
INFRA_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BACKUP_SCRIPT="${INFRA_ROOT}/scripts/backup/02_backup_before_teardown.sh"

echo "=== [1/5] 종료 전 필수 S3 백업 실행 (실패 시 환경 보존 후 즉시 중단) ==="
if ! "${BACKUP_SCRIPT}"; then
  echo "[ABORT] 백업 실패로 클러스터 및 리소스 종료를 중단합니다. 기존 환경이 보존됩니다." >&2
  exit 1
fi

echo "=== [2/5] 로컬 포워더 종료 및 Ingress/NLB 선행 삭제 ==="
pkill -f cw_to_nifi.py 2>/dev/null || true
pkill -f ":8889:.*:8889" 2>/dev/null || true

if command -v kubectl >/dev/null 2>&1; then
  kubectl delete ingress --all -n zerolog --ignore-not-found --timeout=120s || true
  kubectl delete svc -n zerolog -l "service.beta.kubernetes.io/aws-load-balancer-type=nlb" --ignore-not-found --timeout=120s || true
fi

for _ in $(seq 1 24); do
  LB_CNT="$(aws elbv2 describe-load-balancers --region "${REGION}" --query 'length(LoadBalancers)' --output text 2>/dev/null || echo "0")"
  [ "${LB_CNT}" = "0" ] && break
  sleep 5
done

echo "=== [3/5] Terraform 관리 스택 파기 (zoose-target -> aws-k3s-soc, backup-s3 제외) ==="
for stack in zoose-target aws-k3s-soc Z-Login/On-ks/terraform; do
  if [[ "${stack}" == */* ]]; then
    TF_DIR="${INFRA_ROOT}/${stack}"
  else
    TF_DIR="${INFRA_ROOT}/terraform/${stack}"
  fi
  if [ -f "${TF_DIR}/terraform.tfstate" ]; then
    terraform -chdir="${TF_DIR}" destroy -auto-approve
  fi
done

echo "=== [4/5] 고아 리소스 정리 (백업 버킷 ${BACKUP_BUCKET} 영구 보존) ==="
for bucket in $(aws s3api list-buckets --query 'Buckets[?contains(Name,`zerolog`) || contains(Name,`zoose`) || contains(Name,`redmine`)].Name' --output text); do
  if [ "${bucket}" = "${BACKUP_BUCKET}" ] || [[ "${bucket}" == zerolog-backup-* ]]; then
    echo "Preserving backup bucket: ${bucket}"
    continue
  fi
  aws s3 rb "s3://${bucket}" --force || true
done

for lg in $(aws logs describe-log-groups --region "${REGION}" \
  --query 'logGroups[?contains(logGroupName,`zerolog`) || contains(logGroupName,`zoose`) || contains(logGroupName,`redmine`)].logGroupName' --output text); do
  aws logs delete-log-group --region "${REGION}" --log-group-name "${lg}" || true
done

for alloc in $(aws ec2 describe-addresses --region "${REGION}" \
  --query 'Addresses[?AssociationId==null].AllocationId' --output text); do
  aws ec2 release-address --region "${REGION}" --allocation-id "${alloc}" || true
done

for vol in $(aws ec2 describe-volumes --region "${REGION}" --filters Name=status,Values=available \
  --query 'Volumes[].VolumeId' --output text); do
  aws ec2 delete-volume --region "${REGION}" --volume-id "${vol}" || true
done

echo "=== [5/5] 잔존 유료 리소스 0건 및 백업 버킷 보존 확인 ==="
aws s3api head-bucket --bucket "${BACKUP_BUCKET}" --region "${REGION}" >/dev/null

LB_REMAIN="$(aws elbv2 describe-load-balancers --region "${REGION}" --query 'length(LoadBalancers)' --output text)"
VOL_REMAIN="$(aws ec2 describe-volumes --region "${REGION}" --filters Name=status,Values=available --query 'length(Volumes)' --output text)"
LG_REMAIN="$(aws logs describe-log-groups --region "${REGION}" --query 'length(logGroups[?contains(logGroupName,`zerolog`) || contains(logGroupName,`zoose`) || contains(logGroupName,`redmine`)])' --output text)"

if [ "${LB_REMAIN}" != "0" ] || [ "${VOL_REMAIN}" != "0" ] || [ "${LG_REMAIN}" != "0" ]; then
  echo "[ERROR] 잔존 리소스가 남아 있습니다: LB=${LB_REMAIN}, EBS(available)=${VOL_REMAIN}, LogGroup=${LG_REMAIN}" >&2
  exit 1
fi
echo "[OK] 클라우드 자원 소멸 완료 및 S3 백업 버킷(${BACKUP_BUCKET}) 보존 확인"
