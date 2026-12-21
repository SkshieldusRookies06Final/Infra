#!/usr/bin/env bash
set -euo pipefail

PASS=0
WARN=0
FAIL=0

ok()   { printf "[OK]   %s\n" "$1"; PASS=$((PASS + 1)); }
warn() { printf "[WARN] %s\n" "$1"; WARN=$((WARN + 1)); }
fail() { printf "[FAIL] %s\n" "$1"; FAIL=$((FAIL + 1)); }

check_cmd() {
  local cmd="$1"
  local label="${2:-$1}"
  local required="${3:-required}"
  if command -v "$cmd" >/dev/null 2>&1; then
    local ver
    ver=$("$cmd" --version 2>&1 | head -n 1 | tr -d '\r')
    ok "${label}: ${ver}"
  else
    if [ "$required" = "required" ]; then
      fail "${label}: 미설치 (${cmd})"
    else
      warn "${label}: 미설치 (${cmd}, 선택 사항)"
    fi
  fi
}

echo "=== 1. OS & 기본 CLI 도구 확인 ==="
echo "OS     : $(uname -srm)"
check_cmd curl "curl" required
check_cmd python3 "Python 3" required
check_cmd git "Git" required
check_cmd tar "tar" required
check_cmd sha256sum "sha256sum" required
check_cmd ss "ss (포트 점검)" optional
check_cmd jq "jq (JSON 파싱)" optional

if command -v python3 >/dev/null 2>&1; then
  PY_VER=$(python3 -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")')
  ok "Python 버전 확인: ${PY_VER} (3.10+ 권장)"
fi

echo ""
echo "=== 2. 컨테이너 런타임 (Docker / nerdctl) ==="
DOCKER_OK=false
NERDCTL_OK=false

if command -v docker >/dev/null 2>&1; then
  ok "Docker CLI: $(docker --version | head -n 1)"
  if docker compose version >/dev/null 2>&1; then
    ok "Docker Compose: $(docker compose version | head -n 1)"
  else
    fail "Docker Compose 플러그인 미설치 (docker compose)"
  fi
  if docker info >/dev/null 2>&1; then
    ok "Docker 데몬: 정상 응답"
    DOCKER_OK=true
  else
    warn "Docker 데몬: 실행 중이 아니거나 권한 부족 (dockerd/Docker Desktop 확인)"
  fi
else
  warn "Docker CLI: 미설치"
fi

if command -v nerdctl >/dev/null 2>&1; then
  ok "nerdctl CLI: $(nerdctl --version | head -n 1)"
  if nerdctl compose version >/dev/null 2>&1; then
    ok "nerdctl Compose: $(nerdctl compose version 2>&1 | head -n 1)"
  else
    warn "nerdctl compose 사용 불가"
  fi
  if nerdctl info >/dev/null 2>&1; then
    ok "nerdctl / containerd: 정상 응답"
    NERDCTL_OK=true
  else
    warn "nerdctl / containerd: 실행 중이 아니거나 root 권한 필요 (sudo nerdctl 확인)"
  fi
else
  warn "nerdctl CLI: 미설치"
fi

if [ "$DOCKER_OK" = false ] && [ "$NERDCTL_OK" = false ]; then
  fail "사용 가능한 컨테이너 런타임(Docker 또는 nerdctl)이 없습니다."
fi

echo ""
echo "=== 3. 외부 터널 도구 (선택) ==="
if command -v cloudflared >/dev/null 2>&1; then
  ok "cloudflared (WSL): $(cloudflared --version 2>&1 | head -n 1)"
elif [ -x "/mnt/c/Program Files (x86)/cloudflared/cloudflared.exe" ] || \
     [ -x "/mnt/c/Program Files/cloudflared/cloudflared.exe" ]; then
  ok "cloudflared (Windows 설치됨)"
else
  warn "cloudflared: 미설치 (외부 Quick Tunnel 사용 시 설치 필요)"
fi

echo ""
echo "=== 4. 시스템 리소스 (메모리 / 디스크) ==="
MEM_GB=$(free -g 2>/dev/null | awk '/^Mem:/ {print $2}' || echo "0")
if [ "$MEM_GB" -ge 16 ]; then
  ok "RAM: ${MEM_GB}GB (충분)"
elif [ "$MEM_GB" -ge 8 ]; then
  warn "RAM: ${MEM_GB}GB (전체 스택 기동 시 부족할 수 있음, 16GB+ 권장)"
else
  warn "RAM: ${MEM_GB}GB (최소 Redmine 단독 실행 권장)"
fi

DISK_AVAIL=$(df -h . 2>/dev/null | awk 'NR==2 {print $4}' || echo "unknown")
ok "현재 경로 사용 가능 디스크: ${DISK_AVAIL}"

echo ""
echo "=== 5. 주요 포트 사용 현황 ==="
if command -v ss >/dev/null 2>&1; then
  PORTS=(80 3000 3001 5432 5601 6379 8080 8081 8082 8090 9092 9200 18080)
  for p in "${PORTS[@]}"; do
    if ss -lnt | awk '{print $4}' | grep -Eq "(^|:)${p}$"; then
      printf "  [IN USE] port %-5s (현재 기동 중 또는 다른 프로세스 점유)\n" "$p"
    else
      printf "  [FREE]   port %-5s\n" "$p"
    fi
  done
else
  warn "ss 명령어가 없어 포트 현황 점검을 건너뜁니다."
fi

echo ""
echo "========================================"
echo "점검 결과: OK=${PASS} / WARN=${WARN} / FAIL=${FAIL}"
echo "========================================"

if [ "$FAIL" -gt 0 ]; then
  echo "※ [FAIL] 항목을 먼저 설치·조치한 뒤 다시 실행하세요."
  exit 1
fi