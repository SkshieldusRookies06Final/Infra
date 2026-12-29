# 다른 스토리가 만든 Terraform을 모듈로 불러, 매일 아침 apply 한 번에 같이 뜨게 한다.
# 모듈 안의 파일은 원본을 그대로 복사했다. 고칠 때는 원래 담당이 원본을 고치고 여기로 다시 복사한다.
#
#   modules/target-waf        ← G-12 (infra feature/G-12-target-waf · Z-Login/On-ks/terraform/target-waf/waf_alb.tf)
#   modules/collect-cloudtrail ← G-04a (infra feature/G-04a-collect-cloudtrail · terraform/modules/collect-cloudtrail)

# 팀 공인 IP는 저장소에 올리지 않는다(2026-12-29). terraform.tfvars(.gitignore로 막힘)에 넣는다 — terraform.tfvars.example 참고
variable "team_cidrs" {
  type        = list(string)
  description = "Juice Shop ALB에 브라우저로 들어올 팀 공인 IP(/32). terraform.tfvars에서 받는다"

  validation {
    condition     = length(var.team_cidrs) > 0 && alltrue([for c in var.team_cidrs : can(cidrhost(c, 0)) && !endswith(c, "/0")])
    error_message = "team_cidrs는 CIDR 목록이고 전체 공개(/0)는 받지 않는다."
  }
}

# ---------- G-04a: CloudTrail 추적 · 로그 그룹 soc-cloudtrail ----------
# 2026-12-28: 밤사이 로그는 보지 않으므로 추적 · 로그 그룹 · 추적 버킷도 매일 지우고 만든다.
module "collect_cloudtrail" {
  source = "./modules/collect-cloudtrail"

  trail_bucket_force_destroy = true
}

# ---------- G-12: Juice Shop 앞 ALB · AWS WAF(Login-acl) · 로그 그룹 aws-waf-logs-soc ----------
module "target_waf" {
  source = "./modules/target-waf"

  aws_region               = var.aws_region
  target_vpc_id            = aws_vpc.target.id
  target_public_subnet_ids = [aws_subnet.target_public["d"].id, aws_subnet.target_public["a"].id]
  target_ec2_id            = aws_instance.target.id
  # GoTestWAF는 같은 서버에서 ALB 공개 주소로 보낸다(아키텍처 v7 ⑫) → 서버 주소도 허용
  allowed_alb_cidrs = concat(var.team_cidrs, ["${aws_instance.target.public_ip}/32"])
}
