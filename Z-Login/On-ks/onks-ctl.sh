#!/usr/bin/env bash
set -euo pipefail

ONKS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${ONKS_DIR}/../.." && pwd)"
SOC_DIR="${ONKS_DIR}/aws-k3s-soc"
K8S_MANIFEST="${SOC_DIR}/k8s/zerolog-k3s-stack.yaml"
GEN_SSOT_K8S="${SOC_DIR}/k8s/zz-ssot-env.generated.yaml"

sync_ssot_k3s() {
  echo "=== [SSOT] Syncing k3s profile into Z-Login/On-ks ==="
  python3 "${REPO_ROOT}/SSOT/scripts/sync_ssot.py" --target k3s

  if [ ! -f "${ONKS_DIR}/.env.secrets" ]; then
    if [ -f "${REPO_ROOT}/SSOT/secrets.local.env" ]; then
      cp "${REPO_ROOT}/SSOT/secrets.local.env" "${ONKS_DIR}/.env.secrets"
    elif [ -f "${REPO_ROOT}/SSOT/env/secrets.env.example" ]; then
      cp "${REPO_ROOT}/SSOT/env/secrets.env.example" "${ONKS_DIR}/.env.secrets"
      echo "[Init] Created ${ONKS_DIR}/.env.secrets from SSOT/env/secrets.env.example"
    fi
  fi

  set -a
  source "${ONKS_DIR}/.env"
  [ -f "${ONKS_DIR}/.env.secrets" ] && source "${ONKS_DIR}/.env.secrets"
  set +a

  # K8s ConfigMap / Secret 자동 렌더링 (7종 토픽 + k3s 엔드포인트 반영)
  python3 - "${ONKS_DIR}/.env" "${ONKS_DIR}/.env.secrets" "${GEN_SSOT_K8S}" <<'PY'
import sys
from pathlib import Path

env_p, sec_p, out_p = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])

def parse_env(p: Path) -> dict[str, str]:
    res = {}
    if not p.exists():
        return res
    for line in p.read_text(encoding="utf-8").splitlines():
        s = line.strip()
        if not s or s.startswith("#") or "=" not in s:
            continue
        k, v = s.split("=", 1)
        res[k.strip()] = v.strip().strip('"').strip("'")
    return res

envs = parse_env(env_p)
secs = parse_env(sec_p)

lines = [
    "apiVersion: v1",
    "kind: ConfigMap",
    "metadata:",
    "  name: zerolog-ssot-env",
    "  namespace: zerolog",
    "data:",
]
for k, v in envs.items():
    lines.append(f'  {k}: "{v}"')

lines += [
    "---",
    "apiVersion: v1",
    "kind: Secret",
    "metadata:",
    "  name: zerolog-ssot-secrets",
    "  namespace: zerolog",
    "type: Opaque",
    "stringData:",
]
for k, v in secs.items():
    lines.append(f'  {k}: "{v}"')

out_p.write_text("\n".join(lines) + "\n", encoding="utf-8")
print(f"[K8s-SSOT] Generated {out_p}")
PY
}

preflight_check() {
  sync_ssot_k3s
  if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    for img in "${CONTROL_PLANE_IMAGE}" "${FRONTEND_IMAGE}"; do
      if ! docker image inspect "$img" >/dev/null 2>&1; then
        if ! docker pull "$img" >/dev/null 2>&1; then
          echo "[WARN] '$img' Pull 실패 — Docker Hub 인증(docker login)을 진행합니다."
          docker login
          docker pull "$img"
        fi
      fi
    done
  fi
}

usage() {
  cat << USAGE
사용법: ./onks-ctl.sh <명령>

  preflight   SSOT(k3s) 환경변수·시크릿 생성 및 :dev 이미지 인증 점검
  sync-ssot   SSOT/scripts/sync_ssot.py --target k3s 실행 및 K8s ConfigMap/Secret 렌더링
  up          K3s 워크로드 기동 (기본 AWS_OFFLINE=1: AWS 클라우드 미호출, AWS_OFFLINE=0 시 Terraform 포함)
  down        K3s 워크로드 중지 (AWS_OFFLINE=0 시 scripts/03_teardown_to_zero.sh 연동)
  status      현재 K3s 네임스페이스(zerolog) 리소스 및 SSOT 설정 상태 확인
USAGE
}

cmd="${1:-}"
case "$cmd" in
  preflight)
    preflight_check
    echo "[OK] On-ks preflight passed."
    ;;
  sync-ssot)
    sync_ssot_k3s
    ;;
  up)
    preflight_check
    OFFLINE="${AWS_OFFLINE:-1}"
    if [ "$OFFLINE" = "0" ]; then
      echo "=== [AWS_OFFLINE=0] AWS K3s Spot Terraform 프로비저닝 시작 ==="
      cd "$SOC_DIR"
      terraform init -input=false
      terraform apply -auto-approve
    else
      echo "=== [AWS_OFFLINE=1] 클라우드 프로비저닝 생략 — 로컬 K3s 매니페스트 모드 ==="
    fi

    if command -v kubectl >/dev/null 2>&1 && kubectl cluster-info >/dev/null 2>&1; then
      kubectl apply -f "$K8S_MANIFEST"
      kubectl apply -f "$GEN_SSOT_K8S"
      kubectl -n zerolog get pods,svc
    else
      echo "[INFO] 현재 활성화된 K3s/Kubernetes 클러스터 컨텍스트가 없어 매니페스트 렌더링까지만 완료했습니다."
      echo "       (K3s 기동 후 다시 './onks-ctl.sh up' 또는 'kubectl apply -f ${SOC_DIR}/k8s/' 실행)"
    fi
    ;;
  down)
    sync_ssot_k3s
    if command -v kubectl >/dev/null 2>&1 && kubectl cluster-info >/dev/null 2>&1; then
      kubectl delete -f "$GEN_SSOT_K8S" --ignore-not-found=true
      kubectl delete -f "$K8S_MANIFEST" --ignore-not-found=true
    fi
    if [ "${AWS_OFFLINE:-1}" = "0" ] && [ -x "${ONKS_DIR}/scripts/03_teardown_to_zero.sh" ]; then
      bash "${ONKS_DIR}/scripts/03_teardown_to_zero.sh"
    fi
    ;;
  status)
    sync_ssot_k3s
    echo "AWS_OFFLINE=${AWS_OFFLINE:-1} | KAFKA_BOOTSTRAP=${KAFKA_BOOTSTRAP_SERVERS} | ES_URL=${ES_URL}"
    if command -v kubectl >/dev/null 2>&1 && kubectl cluster-info >/dev/null 2>&1; then
      kubectl -n zerolog get all,cm,secret
    else
      echo "[INFO] 활성 K3s 클러스터 없음 (오프라인 준비 상태)"
    fi
    ;;
  *)
    usage
    exit 1
    ;;
esac
