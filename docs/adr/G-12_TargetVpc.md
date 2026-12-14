# G-12 결정과 이유 — Juice Shop과 웹 방화벽이 선다

> 스토리 명세 [`../spec/G-12_TargetVpc.md`](../spec/G-12_TargetVpc.md)의 [결정과 이유](../spec/G-12_TargetVpc.md#결정과-이유)이다. 2026-12-08에 결정 기록을 `docs/adr/` 폴더에 모으면서 옮겼다. 이 스토리에서 담당이 정한 것만 적는다 — 기본 설계서 · 스토리 명세 [이 기능이 하는 일](../spec/G-12_TargetVpc.md#이-기능이-하는-일)이 정한 것은 적지 않는다.

<!-- 담당이 채운다. 이 스토리에서 내가 정한 것과 왜 그렇게 정했는지. 최소 세 행 — 리뷰에서 한 행을 골라 말로 설명한다. -->
| 정한 것 | 다른 선택지 | 이렇게 정한 이유 |
|---|---|---|
| Juice Shop을 호스트에 직접 설치하지 않고 Docker 컨테이너로 격리 실행하며, 호스트의 수집 인증서·에이전트 설정 마운트 차단 및 EC2 IMDSv2(`hop_limit = 1`)를 강제한다. | EC2 호스트 OS에 Node.js로 직접 설치하거나 기본 IMDSv1 허용 | 의도적으로 취약한 애플리케이션이 공격받더라도 호스트 파일 시스템의 수집 자격증명이나 EC2 IAM Role 토큰을 탈취해 관제 백엔드 영역으로 측면 이동하는 것을 차단하기 위해 |
| AWS WAF의 관리형 규칙 그룹 3종(`CommonRuleSet`, `SQLiRuleSet`, `KnownBadInputsRuleSet`)을 `Block`이 아닌 `Count` 모드로 설정하고, 별도 IPSet 규칙(`collect_blocklist_rule_prefix`)만 `Block`으로 동작시킨다. | 관리형 규칙 그룹 3종을 모두 `Block` 모드로 설정 | GoTestWAF(G-18) 공격 트래픽이 WAF에서 전량 차단되면 백엔드 탐지 파이프라인(G-17)이 분석할 실제 공격 요청 로그와 규칙 매칭 데이터를 확보할 수 없기 때문 |
| AWS WAF 로그를 S3 직접 저장 대신 CloudWatch Logs(`aws-waf-logs-soc`, 7일 보관)로 전송하고, Edge 차단용 WAF IPSet과 DB 보강용 PostgreSQL 차단 목록을 분리 관리한다. | AWS WAF 로그를 S3 버킷으로 직접 전송하거나 단일 차단 목록으로 통합 | CloudWatch Logs 구독/폴링 기반 수집 에이전트가 짧은 지연 시간(`180초` 이내) 안에 로그를 읽어 실시간 탐지로 넘길 수 있게 하고, WAF 실시간 차단 목록과 DB 참조 이력의 책임을 분리하기 위해 |
| ALB 인바운드 보안 그룹을 GoTestWAF 및 팀 테스트 IP CIDR로 제한하고, ALB·WAF·대상 EC2를 `modern-nifi`의 `terraform-1` 일일 삭제 주기(`G-10`)에 통합한다. | ALB를 `0.0.0.0/0` 전체 공개로 두거나 관제 대상 인프라를 24시간 상시 유지 | 취약한 웹 애플리케이션의 외부 무단 악용을 방지하는 동시에 매일 종료 시간 이후 유휴 클라우드 리소스 과금을 줄이기 위해 |
