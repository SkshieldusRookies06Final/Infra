# G-11 결정과 이유 — main에 들어가면 자동으로 배포되고 배포 중에도 끊기지 않는다

> 스토리 명세 [`../spec/G-11_Deploy.md`](../spec/G-11_Deploy.md)의 [결정과 이유](../spec/G-11_Deploy.md#결정과-이유)이다. 2026-12-08에 결정 기록을 `docs/adr/` 폴더에 모으면서 옮겼다. 이 스토리에서 담당이 정한 것만 적는다 — 기본 설계서 · 스토리 명세 [이 기능이 하는 일](../spec/G-11_Deploy.md#이-기능이-하는-일)이 정한 것은 적지 않는다.

<!-- 담당이 채운다. 이 스토리에서 내가 정한 것과 왜 그렇게 정했는지. 최소 세 행 — 리뷰에서 한 행을 골라 말로 설명한다. -->
| 정한 것 | 다른 선택지 | 이렇게 정한 이유 |
|---|---|---|
| 무중단 배포(`G-11b`)를 위해 `RollingUpdate(maxUnavailable: 0, maxSurge: 1)`와 함께 AWS Load Balancer Controller의 `Pod Readiness Gate` 및 `preStop(10초)` 훅을 적용한다. | Kubernetes 기본 `RollingUpdate`와 파드 `readinessProbe`만 단독 사용 | 파드 내부 프로세스가 준비되었더라도 ALB Target Group 등록이 완료되기 전에 구 파드가 종료되면 `GET /events` 요청에 `502` 오류가 발생하므로, ALB 헬스 체크 완료 시점과 트래픽 드레이닝을 파드 생명주기와 동기화하기 위해 |
| 클러스터가 종료된 야간 시간대(`17:20~09:30`)에 `main` 병합이 발생하면 GitHub Actions에서 ECR 이미지 빌드·푸시까지만 수행하고 EKS 배포 단계는 정상 건너뜀(`Skipped`) 처리한 뒤 다음 아침 기동 시 반영한다. | 클러스터 미존재 시 CI 워크플로우를 실패로 처리하거나 배포 시마다 EKS를 즉시 생성 | 매일 클러스터를 삭제·재생성하는 G-10 일일 운영 정책과 충돌하지 않으면서도 야간 코드 병합 결과를 다음 날 `09:30` 기동 시 누락 없이 자동 반영하기 위해 |
| GitHub Actions의 EKS 배포 인증은 OIDC 기반 고정 IAM Role을 사용하고, `terraform-1`의 EKS 생성 시 `aws_eks_access_entry`로 해당 Role 권한을 자동 등록한다. | GitHub Secrets에 정적 AWS Access Key를 저장하거나 클러스터 재생성 후 `aws-auth` ConfigMap을 수동 편집 | 장기 자격증명 유출 위험을 제거하고, 매일 새로 생성되는 EKS 클러스터에도 수동 개입 없이 즉시 `kubectl`/배포 파이프라인이 접근할 수 있도록 하기 위해 |
| 컨테이너 이미지는 Amazon ECR에 `git-<short-sha>` 불변 태그와 배포 포인터 태그로 함께 푸시하고, 배포 실패 시 자동 롤백은 범위에서 제외한다. | `latest` 단일 태그만 덮어쓰거나 Argo Rollouts 기반 자동 카나리·롤백 도입 | `latest` 덮어쓰기로 인한 배포 버전 추적 혼선을 방지하면서도, 현재 스토리 범위에서는 `maxUnavailable: 0`을 통해 실패 시 기존 파드 유지(서비스 무중단)에 집중하기 위해 |
