# infra — 로컬 컴포즈 · 클라우드 · 배포

맡는 파트: 인프라 파트

| 폴더 | 무엇 | 스토리 |
|---|---|---|
| `infra/docker-compose.yml` | 로컬 컴포즈 — 전 구간을 복제 수 1로 올린다. `test` 프로필에 시험 컨테이너 | G-01 · G-02 |
| `data/postgres-init/` | PostgreSQL 초기화 파일(테이블 · 서비스 계정). [`data/README.md`](data/README.md) | G-01 · G-02 · G-07 · G-14 |
| `tests/acceptance/` | 인수조건 시험(pytest). [`tests/README.md`](tests/README.md) | 모두 |
| `.env.example` | 컴포즈가 읽는 공통 값의 견본. 비밀 값은 `.env.secrets`(올리지 않는다) | G-01 · G-02 |
| `terraform/` | AWS — VPC · EKS · 관제 대상(Juice Shop · ALB · AWS WAF) · S3 백업 버킷 | G-03 · G-10 · G-12 |
| `k8s/` | 클러스터에 올리는 것 — 서비스 · 작업 · 저장소 · Ingress · NLB | G-03 · G-11 · G-26 |
| `scripts/` | 매일의 기동 · 종료 · 백업 · 복원 | G-10 |

여러 파트가 같이 쓰는 파일(컴포즈 · 인수조건 시험 · PostgreSQL 초기화 파일 · 환경 파일 견본)은 이 레포에 모은다(공통 결정 기록 ADR-154).
경로는 태스크 파일의 `수정 허용`에 적힌 그대로다. 그 경로를 고치는 태스크는 담당 파트와 상관없이 이 레포에 PR을 낸다.

## 처음 받았을 때
1. 레포 넷을 같은 부모 폴더에 나란히 받는다 — `backend` · `frontend` · `infra` · `ml`. 컴포즈가 옆 폴더를 빌드한다.
2. `.env.example`을 `.env`로 복사한다.
3. 인프라 담당에게 `.env.secrets`를 받아 `.env` 옆에 둔다. 없으면 PostgreSQL 초기화와 인증 서비스 기동이 멈춘다.
4. `docker compose -f infra/docker-compose.yml --env-file .env up -d`

구성요소와 버전은 기본 설계서 [구성요소와 버전](docs/spec/02_DevSpec.md) · [실행 환경](docs/spec/02_DevSpec.md)을 따른다.

## 일하는 법
- 설계 문서는 `docs/`에 있다. 문서 레포의 사본이라 여기서 고치지 않는다 — 정본은 [문서 레포](https://github.com/SkshieldusRookies06Final/Document)다. 사본의 범위는 [`docs/README.md`](docs/README.md).
- 브랜치 · 커밋은 문서 레포의 `깃허브_운영_규칙.md`를 따른다.
  - Git-flow: `main`(배포) · `develop` · `feature/G-00`(스토리) · `파트-G00-T-000-이름`(태스크) · `release/S00` · `hotfix/…`.
  - 커밋 제목 앞에 `[G00-T-000]`, 본문 끝에 `스토리: G-00`. 한국어 · 제목 50자 안 · 명사형 끝.
  - `main` · `develop`에는 직접 push하지 않는다. PR · 승인 1명 · 자동 검사 통과.
- 다른 레포와 같이 맡는 스토리는 레포마다 같은 이름의 스토리 브랜치(`feature/G-00`)를 쓴다.
