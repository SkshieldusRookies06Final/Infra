#!/usr/bin/env bash
# check_isolation.sh가 격리가 풀린 컨테이너를 잡아내는지 본다. 가짜 docker로 돌리므로 EC2가 없어도 된다.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "${T:?}"' EXIT
mkdir "${T}/bin"
cat > "${T}/bin/id" <<'C'
#!/usr/bin/env bash
[ "${BREAK:-}" = not_root ] && echo 1000 || echo 0
C
cat > "${T}/bin/docker" <<'C'
#!/usr/bin/env bash
b="${BREAK:-}"
[ "${b}" != no_container ] || exit 1
case "$3" in
  *State.Running*) [ "${b}" = stopped ] && echo false || echo true ;;
  *Restarting*) [ "${b}" = restarting ] && echo true || echo false ;;
  *Mounts*) echo "/var/log/juice-shop $([ "${b}" = cert_mount ] && echo /opt/collector-agent/certs)" ;;
  *Privileged*) [ "${b}" = privileged ] && echo true || echo false ;;
  *SecurityOpt*) [ "${b}" = no_secopt ] && echo || echo no-new-privileges:true ;;
  *NetworkMode*) [ "${b}" = host_net ] && echo "host " || echo "juice-shop_default " ;;
  *Config.Env*) [ "${b}" = aws_env ] && echo AWS_SECRET_ACCESS_KEY=x || echo NODE_ENV=x ;;
  *State.Pid*) echo 123 ;;
esac
C
cat > "${T}/bin/nsenter" <<'C'
#!/usr/bin/env bash
[ "${BREAK:-}" = imds_open ] && printf 200 || printf 000
C
cat > "${T}/bin/curl" <<'C'
#!/usr/bin/env bash
case "$*" in *PUT*) printf 200 ;; *) [ "${BREAK:-}" = imds_v1 ] && printf 200 || printf 401 ;; esac
C
cat > "${T}/bin/find" <<'C'
#!/usr/bin/env bash
[ "${BREAK:-}" = no_log ] || echo /var/log/juice-shop/access.log
C
chmod +x "${T}/bin/"*
export PATH="${T}/bin:${PATH}"
BAD=0
run() { bash "${HERE}/check_isolation.sh" > "${T}/out" 2>&1; }
if run; then echo "PASS 정상이면 통과"; else echo "FAIL 정상인데 실패"; cat "${T}/out"; BAD=1; fi
for b in not_root no_container stopped restarting cert_mount privileged no_secopt host_net aws_env imds_open imds_v1 no_log; do
  if BREAK="${b}" run; then echo "FAIL 잡지 못함: ${b}"; BAD=1; else echo "PASS 잡아냄: ${b}"; fi
done
exit "${BAD}"
