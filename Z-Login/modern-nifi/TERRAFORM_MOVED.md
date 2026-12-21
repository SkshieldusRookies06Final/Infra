# Terraform 인프라 코드 통합 안내

기존 `modern-nifi/terraform-1/`(EKS 3-Tier 및 CloudWatch 초안)은 `_archive/terraform-1/`로 이관되었습니다.

- **현재 활성 AWS 인프라 IaC:** `On-ks/aws-k3s-soc/` (ALB + AWS WAFv2 + CloudWatch Logs + CloudTrail + K3s Spot ASG)
- **로컬 NiFi 연동 브리지:** `On-ks/aws-k3s-soc/scripts/cw_to_nifi.py` -> `nifi-collector:8889/contentListener`
