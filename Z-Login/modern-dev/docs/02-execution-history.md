# modern-dev 실제 실행 및 검증 이력

| 실행 일시 (KST) | 수행 작업 및 명령어 | 실행 환경 | 검증 결과 |
| :--- | :--- | :--- | :--- |
| **2026-12-08 17:08** | `nerdctl-compose.dev.yml` 생성 및 `vite.config.ts` `/api` 프록시·`AnomalyLogFeed.tsx` 방어 패치 | WSL2 Ubuntu / Node + `nerdctl` | `npx tsc --noEmit` 통과 및 HTTP 200 JSON 응답 확인 |
| **2026-12-08 17:25** | 4대 인프라(`ES`, `Kafka`, `PG`, `Redis`) 및 관제 UI 피드 4개 엔드포인트 실측 검증 | `modern-dev` (5종 경량 스택) | `actuator/health` `UP`, `ES :9200` `HTTP 200`, `Redis :6379` `PONG`, UI 4개 주소 정상 접근 |
| **2026-12-10 11:29** | `ADR-001-PG-ControlPlane.md` 작성 및 `backend-spring` PG 관제 API·신형 UI 모듈 추가 | `modern-dev` (`PG 10.13` + `Spring`) | 구형 ES 직결 화면 보존 및 PG 기반 `rules`/`alerts`/`audit_logs` 분리 착수 |
