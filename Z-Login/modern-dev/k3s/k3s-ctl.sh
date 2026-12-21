#!/usr/bin/env bash
set -euo pipefail
[ -z "${KUBECONFIG:-}" ] && [ -r /etc/rancher/k3s/k3s.yaml ] && export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CMD="${1:-status}"

case "$CMD" in
  up)
    kubectl apply --validate=false -f "${DIR}/01-control-plane.yaml"
    kubectl apply --validate=false -f "${DIR}/02-frontend.yaml"
    kubectl -n zerolog rollout status deployment/zerolog-control-plane --timeout=120s
    kubectl -n zerolog rollout status deployment/zerolog-frontend --timeout=90s
    ;;
  down)
    kubectl delete -f "${DIR}/02-frontend.yaml" --ignore-not-found
    kubectl delete -f "${DIR}/01-control-plane.yaml" --ignore-not-found
    ;;
  status)
    kubectl -n zerolog get pods,svc -l 'app in (zerolog-control-plane,zerolog-frontend)'
    ;;
  *)
    echo "Usage: $0 {up|down|status}" >&2; exit 1 ;;
esac
