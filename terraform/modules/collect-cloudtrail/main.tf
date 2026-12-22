locals {
  log_group_name = "soc-cloudtrail" # G-04 명세 고정 이름, 에이전트 설정도 이 이름 씀
  retention_days = 7                # G-03 보관 기간
}

resource "aws_cloudwatch_log_group" "cloudtrail" {
  name              = local.log_group_name
  retention_in_days = local.retention_days
}