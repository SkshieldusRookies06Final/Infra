# 03. 배포 검증 결과 및 트러블슈팅 이력

## 1. 검증 완료 항목
- **AWS WAFv2 실시간 차단 및 로깅:** SQLi 쿼리(`?id=1%20UNION%20SELECT%201,2--`)에 대해 ALB 단에서 `HTTP/1.1 403 Forbidden` 반환 및 `aws-waf-logs-zerolog-soc` 스트림 적재 확인.
- **CloudTrail 감사 로그 직결:** `/aws/cloudtrail/zerolog-soc` 로그 그룹으로 멀티리전·글로벌 API 이벤트 실시간 유입 확인.
- **로컬 하이브리드 연동:** `scripts/cw_to_nifi.py`를 통해 CloudWatch Logs 이벤트를 로컬 `nifi-collector:8889/contentListener`로 `HTTP 200` 전달 및 Kafka `logs.normalized` 토픽 발행 확인.

## 2. 트러블슈팅 기록
1. **Ubuntu 24.04 `apt-get install awscli` 실패:** Ubuntu 24.04 기본 저장소에 `awscli` 패키지가 없어 `user_data`가 중단됨 -> `curl jq unzip` 설치 후 공식 AWS CLI v2 zip을 설치하도록 `k3s_spot_asg.tf` 수정.
2. **K3s `zerolog-frontend` `CrashLoopBackOff`:** 이미지 내부 `nginx.conf`가 `control-plane` 업스트림 DNS를 요구해 기동 실패 -> `k8s/zerolog-k3s-stack.yaml`의 `zerolog-frontend-nginx` ConfigMap 마운트로 해결.
3. **`nerdctl inspect` 다중 네트워크 IP 결합 오류:** `nifi-collector`가 2개 네트워크에 속해 IP가 공백 없이 합쳐짐(`10.4.10.17410.4.13.42`) -> `{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}` 후 첫 번째 토큰만 선택하도록 수정.
4. **로컬 `localhost:80` 404 응답:** Rancher Desktop 내장 Traefik이 `localhost:80`을 점유함 -> WSL `eth0` IP(`http://<ETH0_IP>/`)로 접근하거나 Rancher Desktop에서 `Enable Traefik` 해제.
