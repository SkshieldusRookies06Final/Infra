# 수집 에이전트 역할의 권한 — G-03 명세 180행 · TH-8 · TH-22 · G-23 행위자 행렬
#   로그 그룹 읽기 + 체크포인트 파일 하나의 읽기 · 쓰기뿐이다.
#   로그 그룹 쓰기(logs:PutLogEvents 등)는 주지 않는다 — 가짜 로그 위조 방지. 쓰기는 CloudTrail · WAF 서비스만 한다.
#
# 에이전트 코드(collect/collector-agent, G-04c · G-13b)가 부르는 AWS API는 logs:FilterLogEvents 하나다.
# 그래서 그 하나만, 수집 대상 로그 그룹 둘에만 준다.
#
# 체크포인트 파일: G-23이 닫히기 전에는 서버 안 파일이라 S3 권한이 필요 없다(G-04 명세 142행).
# G-23이 버킷을 만들면 checkpoint_s3_object_arn 에 그 파일 하나의 ARN을 넣는다.

variable "collect_log_group_names" {
  type        = list(string)
  default     = ["soc-cloudtrail", "aws-waf-logs-soc"]
  description = "수집 대상 로그 그룹 — soc-cloudtrail(G-04) · aws-waf-logs-soc(G-12)"
}

variable "checkpoint_s3_object_arn" {
  type        = string
  default     = ""
  description = "G-23의 체크포인트 파일 하나의 ARN (예: arn:aws:s3:::버킷/agent/checkpoint.json). 비우면 S3 권한을 주지 않는다"
}

data "aws_caller_identity" "current" {}

locals {
  collect_log_group_arns = [
    for n in var.collect_log_group_names :
    "arn:aws:logs:${var.aws_region}:${data.aws_caller_identity.current.account_id}:log-group:${n}:*"
  ]
}

resource "aws_iam_role_policy" "target_agent_collect" {
  name = "collect-agent-read-log-groups"
  role = aws_iam_role.target_ec2.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [
        {
          Sid      = "ReadCollectLogGroups"
          Effect   = "Allow"
          Action   = ["logs:FilterLogEvents"]
          Resource = local.collect_log_group_arns
        }
      ],
      var.checkpoint_s3_object_arn == "" ? [] : [
        {
          Sid      = "CheckpointFileOnly"
          Effect   = "Allow"
          Action   = ["s3:GetObject", "s3:PutObject"]
          Resource = [var.checkpoint_s3_object_arn]
        }
      ]
    )
  })
}
