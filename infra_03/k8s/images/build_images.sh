#!/usr/bin/env bash
# 서비스 이미지 빌드(+ 원하면 ECR 올리기) — G-11 자동 배포가 생기기 전까지 쓰는 다리.
#
#   브랜치 표(아래 IMAGES)는 2026-12-28 기준으로 코드가 가장 앞선 브랜치다. 합쳐지면 develop/main으로 바꾼다.
#   작업 폴더는 건드리지 않는다: 원격 브랜치를 git archive로 임시 폴더에 풀어서 빌드한다.
#   태그는 git-<짧은 sha>(G-11 ADR-161). nifi는 Dockerfile 내용의 해시로 태그한다.
#   결과 태그는 images.env 에 적힌다 → up.sh가 매니페스트의 __ECR__/zerolog/<이름>:__TAG__ 를 이 값으로 바꾼다.
#
# 쓰는 법
#   ./build_images.sh                      # 전부 빌드만(로컬 docker)
#   ./build_images.sh gateway auth         # 고른 것만
#   DRY_RUN=1 ./build_images.sh            # 명령만 찍기
#   PUSH=1 ECR=<계정>.dkr.ecr.ap-northeast-2.amazonaws.com ./build_images.sh   # 빌드 + 올리기(AWS 명령 — 담당자가 돌린다)
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="${ROOT:-$(cd "${HERE}/../../.." && pwd)}"   # backend · frontend · ml 저장소가 있는 폴더(코드레포 = 인프라_배포의 위)
K8S="$(cd "${HERE}/.." && pwd)"
OUT_ENV="${OUT_ENV:-${HERE}/images.env}"
ECR="${ECR:-local}"
PUSH="${PUSH:-0}"
DRY_RUN="${DRY_RUN:-0}"
PLATFORM="${PLATFORM:-linux/amd64}"               # 노드가 r6i/r5/r8i-flex(x86_64)

# 이름 | 저장소 | 브랜치 | 빌드 맥락(저장소 안 경로) | Dockerfile(맥락 기준)
IMAGES=(
  "gateway|backend|origin/test/G08a-gateway|.|services/gateway/Dockerfile"
  "auth|backend|origin/develop|.|services/auth/Dockerfile"
  "search|backend|origin/test/G08a-gateway|.|services/search/Dockerfile"
  "alert|backend|origin/feature/G-07e-alert-feed|.|services/alert/Dockerfile"
  "ml|ml|origin/feature/G-36-ml-probability|.|Dockerfile"
  "web|frontend|origin/feature/G-02d-login|web|Dockerfile"
  "detect-job|backend|origin/feature/G-06b-detect-engine|spark|-"
  "nifi|-|-|-|-"
)
# report 는 코드가 없어서 빼 둔다(app/23-placeholders.yaml, 파드 0개).

run() {
  echo "+ $*"
  if [ "${DRY_RUN}" != "1" ]; then "$@"; fi
}

want() {
  [ ${#SELECTED[@]} -eq 0 ] && return 0
  for w in "${SELECTED[@]}"; do [ "$w" = "$1" ] && return 0; done
  return 1
}

SELECTED=("$@")
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

if [ "${PUSH}" = "1" ]; then
  [ "${ECR}" = "local" ] && { echo "PUSH=1 이면 ECR=<레지스트리 주소>를 준다"; exit 1; }
  if [ "${DRY_RUN}" != "1" ]; then
    aws ecr get-login-password --region ap-northeast-2 | docker login --username AWS --password-stdin "${ECR}"
  else
    echo "+ aws ecr get-login-password | docker login ${ECR}"
  fi
fi

: > "${OUT_ENV}.tmp"
for row in "${IMAGES[@]}"; do
  IFS='|' read -r name repo branch ctx dockerfile <<<"${row}"
  want "${name}" || continue

  if [ "${name}" = "nifi" ]; then
    tag="nifi-$(sha1sum "${K8S}/nifi/Dockerfile" | cut -c1-10)"
    image="${ECR}/zerolog/nifi:${tag}"
    run docker build --platform "${PLATFORM}" -t "${image}" "${K8S}/nifi"
  else
    [ "${DRY_RUN}" = "1" ] || git -C "${ROOT}/${repo}" fetch -q origin "${branch#origin/}" || echo "경고: ${repo} ${branch} fetch 실패 — 로컬에 있는 원격 브랜치로 빌드"
    sha="$(git -C "${ROOT}/${repo}" rev-parse --short "${branch}")"
    tag="git-${sha}"
    image="${ECR}/zerolog/${name}:${tag}"
    src="${WORK}/${name}"
    mkdir -p "${src}"
    git -C "${ROOT}/${repo}" archive "${branch}" | tar -x -C "${src}"
    if [ "${name}" = "detect-job" ]; then
      # 백엔드에 패키징 설정이 없다 → 인프라가 가진 assembly 설정을 빌드할 때만 넣는다(spark/Dockerfile)
      run docker build --platform "${PLATFORM}" -f "${K8S}/spark/Dockerfile" \
        --build-context infra="${K8S}/spark" -t "${image}" "${src}/${ctx}"
    else
      run docker build --platform "${PLATFORM}" -f "${src}/${ctx}/${dockerfile}" -t "${image}" "${src}/${ctx}"
    fi
  fi

  if [ "${PUSH}" = "1" ]; then run docker push "${image}"; fi
  var="TAG_$(echo "${name}" | tr '-' '_')"
  echo "${var}=${tag}" >> "${OUT_ENV}.tmp"
  echo "  => ${image}"
done

# 이번에 빌드하지 않은 이미지의 태그는 예전 images.env 값을 남긴다
if [ -f "${OUT_ENV}" ]; then
  grep -v -F -f <(cut -d= -f1 "${OUT_ENV}.tmp" | sed 's/$/=/') "${OUT_ENV}" >> "${OUT_ENV}.tmp" || true
fi
sort -o "${OUT_ENV}" "${OUT_ENV}.tmp"; rm -f "${OUT_ENV}.tmp"
echo "태그 기록: ${OUT_ENV}"
cat "${OUT_ENV}"
