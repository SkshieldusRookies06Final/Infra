#!/usr/bin/env bash
# 아침 기동 (09:30) — 아키텍처 v7 · G-03 [주소가 정해지는 순서] · G-10
#   terraform apply 가 끝난 뒤 이 스크립트 하나로 클러스터 안을 다 올린다. 저녁에는 down.sh.
#
#   1) kubeconfig 연결            2) LB 컨트롤러(install_lbc.sh)
#   3) 네임스페이스 · StorageClass  4) 시크릿(secrets.env → postgres-secrets · nifi-secrets · app-secrets)
#   5) 데이터 계층: PostgreSQL(초기화 ConfigMap) · ES · Redis
#   6) 카프카(deploy_kafka.sh — NLB 주소 → 브로커 → 토픽)
#   7) NiFi → ES 색인 틀 · 흐름 올리기 Job        8) 탐지 작업(기본 0개)
#   9) 데이터 계층 NetworkPolicy
#  10) 앱 계층(이미지 태그는 images/images.env)  11) 앱 NetworkPolicy · Ingress(ALB) → 주소 출력
#  12) Redmine(Redmine_AWS_전달/scripts/redmine/redmine.sh up — S3의 최근 백업을 넣는다.
#      HTTPS ALB를 붙인다: 화면과 같은 인증서(UI_CERT_ARN) · 팀 주소만(TEAM_CIDRS). 2026-12-29 팀장 결정, 12/23 "LB 없음"을 바꿈)
#
# 쓰는 법:
#   ./up.sh                    # 전부
#   FROM=7 ./up.sh                         # 7단계부터(중간에 멈춘 뒤 이어서)
#   RENDER_ONLY=1 ./up.sh                                   # 클러스터에 아무것도 안 하고 채운 매니페스트만 out/ 에 쓴다
#   REDMINE=0 ./up.sh                                       # Redmine을 올리지 않는다
#   REDMINE_FROM=../../../mid_20261223_1421_T004 ./up.sh     # S3 말고 이 백업 폴더로 Redmine을 채운다(처음 올릴 때)
#   REDMINE_LB=0 ./up.sh                                    # Redmine ALB를 붙이지 않는다(port-forward로만 본다)
# 필요한 것: secrets.env(secrets.env.example 참고), images/images.env(build_images.sh 결과)
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
K8S="$(cd "${HERE}/.." && pwd)"
SECRETS="${SECRETS:-${K8S}/secrets.env}"
IMAGES_ENV="${IMAGES_ENV:-${K8S}/images/images.env}"
OUT="${OUT:-${K8S}/out}"
FROM="${FROM:-1}"
RENDER_ONLY="${RENDER_ONLY:-0}"
DETECT_REPLICAS="${DETECT_REPLICAS:-0}"
ALERT_WRITER_REPLICAS="${ALERT_WRITER_REPLICAS:-0}"   # G-07a 이미지가 생기면 1
REGION="${AWS_REGION:-ap-northeast-2}"
REDMINE="${REDMINE:-1}"
REDMINE_DIR="${REDMINE_DIR:-$(cd "${K8S}/../.." && pwd)/Redmine_AWS_전달}"   # 기본: 코드레포/Redmine_AWS_전달
REDMINE_FROM="${REDMINE_FROM:-}"
REDMINE_LB="${REDMINE_LB:-1}"
DATA_NS=zerolog-data
APP_NS=zerolog-app

step() { [ "$1" -ge "${FROM}" ]; }
say() { echo ""; echo "=== [$1/12] $2"; }

# ---------- 값 읽기 · 검사 ----------
[ -f "${SECRETS}" ] || { echo "[중단] ${SECRETS} 가 없다 — secrets.env.example 을 복사해서 채운다"; exit 2; }
[ -f "${IMAGES_ENV}" ] || { echo "[중단] ${IMAGES_ENV} 가 없다 — images/build_images.sh 를 먼저 돌린다"; exit 2; }
set -a; . "${SECRETS}"; . "${IMAGES_ENV}"; set +a

PG_KEYS=(POSTGRES_PASSWORD AUTH_DB_PASSWORD DETECT_DB_PASSWORD NIFI_DB_PASSWORD ALERT_DB_PASSWORD REPORT_DB_PASSWORD ML_EXPORT_DB_PASSWORD)
APP_KEYS=(JWT_SECRET EMPLOYEE_KEY AUTH_DB_PASSWORD ALERT_DB_PASSWORD REPORT_DB_PASSWORD)
missing=()
for k in "${PG_KEYS[@]}" JWT_SECRET EMPLOYEE_KEY NIFI_USERNAME NIFI_PASSWORD ECR UI_CERT_ARN TEAM_CIDRS; do
  [ -n "${!k:-}" ] || missing+=("$k")
done
[ "${RENDER_ONLY}" = "1" ] || [ -n "${CERT_DIR:-}" ] || missing+=(CERT_DIR)
[ ${#missing[@]} -eq 0 ] || { echo "[중단] secrets.env 에 빈 값: ${missing[*]}"; exit 2; }
[ ${#NIFI_PASSWORD} -ge 12 ] || { echo "[중단] NIFI_PASSWORD 는 12자 이상(NiFi 단일 사용자 규칙)"; exit 2; }
[ ${#JWT_SECRET} -ge 32 ] || { echo "[중단] JWT_SECRET 은 32자 이상"; exit 2; }

# ---------- 매니페스트 채우기 ----------
# __ECR__/zerolog/<이름>:__TAG__ → ${ECR}/zerolog/<이름>:${TAG_<이름>}
IMAGE_NAMES=(gateway web auth search alert report ml nifi detect-job)
PLACEHOLDER_IMAGES=" report "     # 코드가 없어 파드 0개 — 태그가 없어도 된다
SED_ARGS=()
for n in "${IMAGE_NAMES[@]}"; do
  var="TAG_${n//-/_}"
  tag="${!var:-}"
  if [ -z "${tag}" ]; then
    if [[ "${PLACEHOLDER_IMAGES}" == *" ${n} "* ]]; then tag="none"; else echo "[중단] images.env 에 ${var} 가 없다"; exit 2; fi
  fi
  SED_ARGS+=(-e "s|__ECR__/zerolog/${n}:__TAG__|${ECR}/zerolog/${n}:${tag}|g")
done
SED_ARGS+=(-e "s|__UI_CERT_ARN__|${UI_CERT_ARN}|g" -e "s|__TEAM_CIDRS__|${TEAM_CIDRS}|g"
           -e "s|__MODEL_S3_URI__|${MODEL_S3_URI:-none}|g")

rm -rf "${OUT}"; mkdir -p "${OUT}"
for dir in app nifi spark; do
  mkdir -p "${OUT}/${dir}"
  for f in "${K8S}/${dir}"/*.yaml; do
    sed "${SED_ARGS[@]}" "$f" > "${OUT}/${dir}/$(basename "$f")"
  done
done
left="$(grep -rlE "__[A-Z0-9_]+__" "${OUT}" || true)"
[ -z "${left}" ] || { echo "[중단] 못 채운 자리표시가 있다:"; grep -rnoE "__[A-Z0-9_]+__" "${OUT}"; exit 2; }
echo "채운 매니페스트: ${OUT}"
if [ "${RENDER_ONLY}" = "1" ]; then echo "RENDER_ONLY=1 — 여기서 멈춘다"; exit 0; fi

TF_DIR="${TF_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../terraform/daily" && pwd)}"   # 기본: 인프라_배포/terraform/daily
CLUSTER_NAME="$(terraform -chdir="${TF_DIR}" output -raw cluster_name)"

if step 1; then
  say 1 "kubeconfig (${CLUSTER_NAME})"
  aws eks update-kubeconfig --region "${REGION}" --name "${CLUSTER_NAME}"
  kubectl wait --for=condition=Ready nodes --all --timeout=10m
fi

if step 2; then
  say 2 "AWS Load Balancer Controller"
  TF_DIR="${TF_DIR}" bash "${HERE}/install_lbc.sh"
fi

if step 3; then
  say 3 "네임스페이스 · StorageClass"
  kubectl apply -f "${K8S}/kafka/00-gp3-storageclass.yaml" -f "${K8S}/kafka/01-namespace.yaml" -f "${K8S}/app/00-namespace.yaml"
fi

secret_from_keys() {   # 네임스페이스 시크릿이름 키...
  local ns="$1" name="$2"; shift 2
  local args=()
  for k in "$@"; do args+=(--from-literal="${k}=${!k}"); done
  kubectl -n "${ns}" create secret generic "${name}" "${args[@]}" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  echo "  ${ns}/${name} (${#} 개 값)"
}

if step 4; then
  say 4 "시크릿"
  secret_from_keys "${DATA_NS}" postgres-secrets "${PG_KEYS[@]}"
  secret_from_keys "${DATA_NS}" nifi-secrets NIFI_USERNAME NIFI_PASSWORD
  secret_from_keys "${APP_NS}" app-secrets "${APP_KEYS[@]}"
fi

if step 5; then
  say 5 "데이터 계층 — PostgreSQL · Elasticsearch · Redis"
  kubectl -n "${DATA_NS}" create configmap postgres-init --from-file="${K8S}/data/postgres-init/" \
    --dry-run=client -o yaml | kubectl apply -f -
  kubectl apply -f "${K8S}/data/30-postgres.yaml" -f "${K8S}/data/10-elasticsearch.yaml" -f "${K8S}/data/20-redis.yaml"
  kubectl -n "${DATA_NS}" rollout status statefulset/postgres --timeout=10m
  kubectl -n "${DATA_NS}" rollout status statefulset/elasticsearch --timeout=15m
  kubectl -n "${DATA_NS}" rollout status deploy/redis --timeout=5m
fi

if step 6; then
  say 6 "카프카"
  CERT_DIR="${CERT_DIR}" TF_DIR="${TF_DIR}" bash "${HERE}/deploy_kafka.sh"
fi

if step 7; then
  say 7 "NiFi · 흐름 올리기"
  kubectl -n "${DATA_NS}" create configmap nifi-flows \
    --from-file="${K8S}/nifi/flows/normalize.json" --from-file="${K8S}/nifi/flows/load.json" \
    --from-file="${K8S}/nifi/load_flows.py" --dry-run=client -o yaml | kubectl apply -f -
  kubectl -n "${DATA_NS}" create configmap es-template --from-file="${K8S}/nifi/es/events-template.json" \
    --dry-run=client -o yaml | kubectl apply -f -
  kubectl apply -f "${OUT}/nifi/10-nifi.yaml"
  kubectl -n "${DATA_NS}" rollout status statefulset/nifi --timeout=15m
  kubectl -n "${DATA_NS}" delete job nifi-load-flows --ignore-not-found
  kubectl apply -f "${OUT}/nifi/20-load-flows-job.yaml"
  kubectl -n "${DATA_NS}" wait --for=condition=complete job/nifi-load-flows --timeout=15m
  kubectl -n "${DATA_NS}" logs job/nifi-load-flows -c load-flows | tail -12
fi

if step 8; then
  say 8 "탐지 작업 (파드 ${DETECT_REPLICAS}개)"
  kubectl apply -f "${OUT}/spark/10-detect-job.yaml"
  kubectl -n "${DATA_NS}" scale deploy/detect-job --replicas="${DETECT_REPLICAS}"
fi

if step 9; then
  say 9 "데이터 계층 NetworkPolicy"
  kubectl apply -f "${K8S}/data/40-networkpolicy.yaml"
fi

if step 10; then
  say 10 "앱 계층"
  for f in 10-gateway 11-web 20-auth 21-search 22-alert 23-placeholders 30-ml; do
    kubectl apply -f "${OUT}/app/${f}.yaml"
  done
  kubectl -n "${APP_NS}" scale deploy/alert-writer --replicas="${ALERT_WRITER_REPLICAS}"
  if [ -z "${MODEL_S3_URI:-}" ]; then
    echo "  MODEL_S3_URI 가 비어 ML 파드를 0개로 둔다(모델 파일 전달 G36-T-005 대기)"
    kubectl -n "${APP_NS}" scale deploy/ml --replicas=0
  fi
  for d in gateway web auth search alert; do
    kubectl -n "${APP_NS}" rollout status "deploy/${d}" --timeout=10m
  done
  [ -z "${MODEL_S3_URI:-}" ] || kubectl -n "${APP_NS}" rollout status deploy/ml --timeout=10m
fi

if step 11; then
  say 11 "앱 NetworkPolicy · Ingress(ALB)"
  kubectl apply -f "${OUT}/app/50-networkpolicy.yaml"
  kubectl apply -f "${OUT}/app/40-ingress.yaml"
  ALB=""
  for _ in $(seq 1 60); do
    ALB="$(kubectl -n "${APP_NS}" get ingress console -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)"
    [ -n "${ALB}" ] && break
    sleep 5
  done
  [ -n "${ALB}" ] || { echo "[중단] ALB 주소가 안 나온다 — kubectl -n kube-system logs deploy/aws-load-balancer-controller"; exit 1; }
  echo "관제 화면: https://${ALB}  (자체 서명 인증서 — 브라우저 경고는 정상. 주소는 매일 바뀐다)"
fi

if step 12; then
  say 12 "Redmine"
  if [ "${REDMINE}" = "0" ]; then
    echo "  REDMINE=0 — 올리지 않는다"
  else
    [ -f "${REDMINE_DIR}/scripts/redmine/redmine.sh" ] || { echo "[중단] ${REDMINE_DIR}/scripts/redmine/redmine.sh 가 없다 — REDMINE_DIR 을 주거나 REDMINE=0"; exit 1; }
    # 자동 백업(IRSA 역할이 필요해 이 클러스터에서는 못 쓴다)은 켜지 않는다. 백업은 down.sh가 redmine.sh down으로 한다
    # ALB: 팀원이 각자 접속하도록 붙인다(2026-12-29). 저녁에 down.sh가 ingress를 먼저 지워 ALB도 같이 지워진다
    RM_ARGS=(up --yes)
    [ -z "${REDMINE_FROM}" ] || RM_ARGS+=("--from=$(cd "${REDMINE_FROM}" && pwd)")
    if [ "${REDMINE_LB}" = "0" ]; then
      RM_ENV=(-u CERT_ARN -u ALLOW_CIDRS)
    else
      RM_ENV=("CERT_ARN=${UI_CERT_ARN}" "ALLOW_CIDRS=${TEAM_CIDRS}")
    fi
    env -u BACKUP_ROLE_ARN "${RM_ENV[@]}" \
      bash "${REDMINE_DIR}/scripts/redmine/redmine.sh" "${RM_ARGS[@]}" \
      || { echo "[중단] Redmine을 올리지 못했다. S3에 백업이 아직 없으면 REDMINE_FROM=백업폴더 로 FROM=12 부터 다시 한다"; exit 1; }
    if [ "${REDMINE_LB}" = "0" ]; then
      echo "  Redmine 확인: kubectl -n redmine port-forward svc/redmine-svc 3090:80 → http://localhost:3090"
    else
      echo "  Redmine: https://$(kubectl -n redmine get ingress redmine-ingress -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')  (팀 주소에서만 · 처음 몇 분은 503/DNS 없음일 수 있다 · 주소는 매일 바뀐다)"
    fi
  fi
fi

echo ""
echo "=== 완료"
