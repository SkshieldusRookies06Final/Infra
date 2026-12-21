#!/usr/bin/env bash
set -euo pipefail

ACTION="${1:-plan}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="${SCRIPT_DIR}/../../terraform"

cd "${TF_DIR}"
terraform init -input=false

case "${ACTION}" in
  validate)
    terraform validate
    ;;
  plan)
    terraform validate
    terraform plan -out=tfplan
    ;;
  apply)
    terraform validate
    terraform apply -input=false tfplan
    ;;
  destroy)
    terraform destroy
    ;;
  *)
    echo "Usage: $0 {validate|plan|apply|destroy}"
    exit 1
    ;;
esac
