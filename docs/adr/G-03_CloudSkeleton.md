# G-03 결정과 이유 — EKS에서 견본 한 건이 끝까지 간다

> 스토리 명세 [`../spec/G-03_CloudSkeleton.md`](../spec/G-03_CloudSkeleton.md)의 [결정과 이유](../spec/G-03_CloudSkeleton.md#결정과-이유)이다. 2026-12-08에 결정 기록을 `docs/adr/` 폴더에 모으면서 옮겼다. 이 스토리에서 담당이 정한 것만 적는다 — 기본 설계서 · 스토리 명세 [이 기능이 하는 일](../spec/G-03_CloudSkeleton.md#이-기능이-하는-일)이 정한 것은 적지 않는다.

<!-- 담당이 채운다. 이 스토리에서 내가 정한 것과 왜 그렇게 정했는지. 최소 세 행 — 리뷰에서 한 행을 골라 말로 설명한다. -->
| 정한 것 | 다른 선택지 | 이렇게 정한 이유 |
|---|---|---|
| NLB의 외부 포트(`9094`, `9095`, `9096`)를 Kafka 브로커 0·1·2 파드에 1:1 고정 매핑(`target-type: ip`)하고, NLB DNS 생성 완료 후 `KAFKA_ADVERTISED_LISTENERS`를 주입하는 2단계 순서를 적용한다. | 단일 NLB 리스너 포트에서 3개 브로커로 라운드로빈 분산하거나 `NodePort`로 노출 | Kafka 프로듀서는 초기 부트스트랩 이후 메타데이터에 담긴 특정 브로커 주소로 직접 재접속하므로, 단일 포트 라운드로빈 시 브로커 오라우팅이 발생하고 NLB DNS가 확정된 뒤에야 브로커가 올바른 외부 주소를 광고할 수 있기 때문 |
| 파드 간 네트워크 격리를 위해 Calico·Cilium 등 서드파티 CNI를 추가하지 않고 AWS VPC CNI(`amazon-vpc-cni-k8s`)의 내장 NetworkPolicy 기능을 활성화한다. | Calico 또는 Cilium을 별도 DaemonSet으로 설치 | EKS 기본 애드온인 VPC CNI의 설정 플래그 활성화만으로 네임스페이스 단위 접근 제어가 가능해, 추가 CNI 오버헤드와 노드 자원 소모 없이 운영 복잡도를 줄이기 위해 |
| AWS Load Balancer Controller는 Terraform `helm_release`와 IRSA(OIDC 기반 전용 IAM Role) 조합으로 배포하고, NLB 보안 그룹에 허용 IP CIDR(`loadBalancerSourceRanges`)을 명시한다. | `eksctl` 수동 명령 설치, 정적 IAM Access Key 마운트, 또는 NLB `0.0.0.0/0` 개방 | `terraform apply` 단일 실행으로 권한과 컨트롤러 배포를 일관되게 재현하고, 정적 자격증명 유출 위험과 불특정 외부 IP의 수집 포트 접근을 동시에 차단하기 위해 |
| NLB TargetGroup의 TCP 헬스 체크 포트를 Kafka 클라이언트 통신 포트(`9094~9096`)와 분리한다. | Kafka 클라이언트 리스너 포트를 NLB 헬스 체크 대상으로 그대로 사용 | NLB가 주기적으로 보내는 빈 TCP 연결·종료 프로브가 Kafka 브로커의 프로토콜 파서에 부딪혀 `InvalidReceiveException` 로그를 대량 유발하는 문제를 방지하기 위해 |
| EKS 클러스터 종료(`terraform destroy`) 전 Redmine PostgreSQL 덤프와 수집 위치 상태 파일을 `ap-northeast-2` S3 버킷(IRSA 최소 권한 적용)으로 백업한다. | EBS 볼륨을 수동 보존하거나 백업 없이 클러스터 일괄 삭제 | 검증 완료 후 클라우드 인프라 비용 절감을 위해 클러스터를 삭제하더라도, 프로젝트 이슈 이력과 로그 수집 오프셋 상태를 안전하게 재사용할 수 있도록 보장하기 위해 |
