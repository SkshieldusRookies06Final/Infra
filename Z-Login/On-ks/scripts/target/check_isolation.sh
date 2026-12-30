#!/usr/bin/env bash
# Juice Shop 컨테이너의 격리를 본다(G12-T-001). 관제 대상 EC2 안에서 root로 돌린다. 조회만 한다.
#   컨테이너 이미지에 셸이 없어 docker inspect와 호스트의 nsenter로 확인한다.
set -uo pipefail

NAME="${1:-zerolog-juice-shop}"
LOG_DIR="/var/log/juice-shop"
IMDS="http://169.254.169.254"
BAD=0
# 다른 곳에서 돌리면 "없음"이 통과로 보일 수 있어 먼저 멈춘다.
stop() { echo "[중단] $1"; exit 2; }
[ "$(id -u)" = 0 ] || stop "root로 돌린다: sudo bash $0"
command -v docker >/dev/null || stop "docker가 없다. 관제 대상 EC2(zerolog-target-ec2) 안에서 돌린다. 지금: $(hostname)"
docker inspect "${NAME}" >/dev/null 2>&1 || stop "컨테이너가 없다: ${NAME}"
check() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: $2 (기대: $3)"; BAD=1; fi; }
get() { docker inspect -f "$1" "${NAME}"; }

check "실행 중" "$(get '{{.State.Running}}')" true
check "재시작을 반복하지 않음" "$(get '{{.State.Restarting}}')" false
check "호스트와 나누는 경로는 로그 폴더 하나" "$(get '{{range .Mounts}}{{if eq .Type "bind"}}{{.Source}} {{end}}{{end}}' | xargs)" "${LOG_DIR}"
check "특권 모드 아님" "$(get '{{.HostConfig.Privileged}}')" false
check "권한 상승 금지" "$(get '{{range .HostConfig.SecurityOpt}}{{.}} {{end}}' | grep -c 'no-new-privileges')" 1
check "호스트 네트워크 · PID를 쓰지 않음" "$(get '{{.HostConfig.NetworkMode}} {{.HostConfig.PidMode}}' | grep -cw host)" 0
check "AWS 자격 증명을 넘기지 않음" "$(get '{{range .Config.Env}}{{println .}}{{end}}' | grep -c '^AWS_')" 0

# 호스트에서는 받아지고(비교 기준) 컨테이너의 네트워크에서는 받아지지 않아야 한다.
token() { "$@" curl -s -m 3 -o /dev/null -w '%{http_code}' -X PUT -H 'X-aws-ec2-metadata-token-ttl-seconds: 60' "${IMDS}/latest/api/token"; }
PID="$(get '{{.State.Pid}}')"
check "호스트의 IMDSv2 응답" "$(token env)" 200
check "컨테이너에서 IMDSv2 토큰을 못 받음" "$(token nsenter -t "${PID}" -n)" 000
check "토큰 없는 IMDSv1은 거절" "$(curl -s -m 3 -o /dev/null -w '%{http_code}' "${IMDS}/latest/meta-data/")" 401

if [ -s "${LOG_DIR}/access.log" ] || [ -n "$(find "${LOG_DIR}" -name 'access.log*' -size +0 2>/dev/null)" ]; then
  echo "PASS 접속 로그가 호스트에 쌓임"
else
  echo "FAIL 접속 로그가 없다(${LOG_DIR})"; BAD=1
fi
exit "${BAD}"
