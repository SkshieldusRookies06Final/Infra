#!/usr/bin/env bash
# 관제 화면 HTTPS용 자체 서명 인증서를 한 번 만든다 — G-03 [화면의 인증서] · G-10 151행
#   도메인이 없어 openssl로 만들고 ACM에 한 번 올린다(상시 Terraform이 올린다). 매일 지우지 않는다.
#   ALB 주소는 매일 바뀌어 인증서 이름과 맞지 않는다 → 브라우저 경고를 수락하고 들어간다(명세 283행).
#   Kafka 브로커 인증서와는 다른 것이다.
#
# 만드는 것 (OUT_DIR, 기본 ./ui-cert):  ui.crt · ui.key   ← git에 올리지 않는다. 팀 드라이브에 보관.
# 쓰는 법:  ./make_ui_cert.sh [OUT_DIR]
set -euo pipefail
export MSYS_NO_PATHCONV=1

OUT_DIR="${1:-./ui-cert}"
DAYS="${CERT_DAYS:-120}" # 최종 발표(02/02)까지

command -v openssl >/dev/null || { echo "[중단] openssl 이 없다"; exit 2; }
[ -e "${OUT_DIR}/ui.crt" ] && { echo "[중단] ${OUT_DIR}/ui.crt 가 이미 있다"; exit 2; }
mkdir -p "${OUT_DIR}"

# ACM 가져오기 조건: RSA 2048 · 암호 없는 PEM 키
openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days "${DAYS}" \
  -subj "/CN=zerolog-console" \
  -addext "subjectAltName=DNS:zerolog-console" \
  -keyout "${OUT_DIR}/ui.key" -out "${OUT_DIR}/ui.crt"
chmod 600 "${OUT_DIR}/ui.key"

openssl x509 -in "${OUT_DIR}/ui.crt" -noout -subject -enddate
echo "→ 상시 Terraform의 ui_cert_dir 에 이 폴더를 준다."
