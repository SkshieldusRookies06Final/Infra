#!/usr/bin/env bash
# 브로커 바깥 리스너의 자체 서명 인증서를 한 번 만든다 — G-03 [브로커의 TLS 인증서]
#   openssl로 직접 만든다(AWS Private CA 안 씀). 관제 화면 인증서와는 다른 것이다.
#   2026-12-28 결정: 한 번 만들어 팀 드라이브에 보관하고, 매일 아침 이 파일로 시크릿만 다시 만든다.
#
# 만드는 것 (OUT_DIR, 기본 ./kafka-certs)
#   kafka.keystore.p12           브로커 키스토어 → 쿠버네티스 시크릿 kafka-tls
#   kafka-ca.pem                 보내는 쪽(수집 에이전트 · Fluent Bit · 리플레이)이 이것만 믿게 고정한다
#   keystore-password.txt        키스토어 암호
#
# 이 폴더는 git에 올리지 않는다. 팀 드라이브에 보관한다.
#
# 쓰는 법:  KAFKA_KEYSTORE_PASSWORD='12자 이상' ./make_kafka_certs.sh [OUT_DIR]
set -euo pipefail
export MSYS_NO_PATHCONV=1

OUT_DIR="${1:-./kafka-certs}"
PW="${KAFKA_KEYSTORE_PASSWORD:?KAFKA_KEYSTORE_PASSWORD 에 키스토어 암호를 넣는다}"
DAYS="${CERT_DAYS:-120}" # 최종 발표(02/02)까지 쓰도록 넉넉히. 로컬 검증용은 30일이었다

[ "${#PW}" -ge 12 ] || { echo "[중단] 암호는 12자 이상"; exit 2; }
command -v openssl >/dev/null || { echo "[중단] openssl 이 없다"; exit 2; }
if [ -e "${OUT_DIR}/kafka.keystore.p12" ]; then
  echo "[중단] ${OUT_DIR}/kafka.keystore.p12 가 이미 있다. 다시 만들면 보내는 쪽의 고정 인증서도 바꿔야 한다."
  exit 2
fi

mkdir -p "${OUT_DIR}"
cd "${OUT_DIR}"

# 보내는 쪽은 주소 이름을 검사하지 않는다(NLB 주소가 매일 바뀐다). 그래서 이름은 아무것이나 된다.
openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days "${DAYS}" \
  -subj "/CN=zerolog-collect" \
  -keyout kafka.key -out kafka-ca.pem

openssl pkcs12 -export -name kafka \
  -in kafka-ca.pem -inkey kafka.key \
  -out kafka.keystore.p12 -passout "pass:${PW}"

printf '%s' "${PW}" > keystore-password.txt
rm -f kafka.key # 개인 키는 키스토어 안에만 남긴다
chmod 600 kafka.keystore.p12 keystore-password.txt

echo "[완료] $(pwd)"
openssl x509 -in kafka-ca.pem -noout -subject -enddate
echo "→ 이 폴더를 팀 드라이브에 올리고, kafka-ca.pem 을 수집 에이전트 · Fluent Bit · 리플레이 담당에게 준다."
