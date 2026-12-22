locals {
  log_group_name = "soc-cloudtrail" # G-04 명세 고정 이름, 에이전트 설정도 이 이름 씀
  retention_days = 7                # G-03 보관 기간
}

resource "aws_cloudwatch_log_group" "cloudtrail" {
  name              = local.log_group_name
  retention_in_days = local.retention_days
}

data "aws_caller_identity" "current" {} # 버킷 정책에 넣을 계정 번호

resource "aws_s3_bucket" "trail" {
  bucket_prefix = "soc-cloudtrail-" # 버킷 이름은 전 세계에서 하나라 뒤에 자동으로 글자 붙임
  force_destroy = var.trail_bucket_force_destroy
}

resource "aws_s3_bucket_policy" "trail" {
  bucket = aws_s3_bucket.trail.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AWSCloudTrailAclCheck" # 추적이 버킷 권한부터 확인함
        Effect    = "Allow"
        Principal = { Service = "cloudtrail.amazonaws.com" }
        Action    = "s3:GetBucketAcl"
        Resource  = aws_s3_bucket.trail.arn
      },
      {
        Sid       = "AWSCloudTrailWrite" # 우리 계정 경로에만 쓰게 함
        Effect    = "Allow"
        Principal = { Service = "cloudtrail.amazonaws.com" }
        Action    = "s3:PutObject"
        Resource  = "${aws_s3_bucket.trail.arn}/AWSLogs/${data.aws_caller_identity.current.account_id}/*"
        Condition = {
          StringEquals = { "s3:x-amz-acl" = "bucket-owner-full-control" }
        }
      }
    ]
  })
}

resource "aws_iam_role" "trail_to_logs" {
  name_prefix = "soc-cloudtrail-to-logs-" # 역할 이름도 계정 안에서 겹치면 안 돼서 뒤에 자동으로 글자 붙임
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "cloudtrail.amazonaws.com" } # CloudTrail 서비스만 이 역할을 넘겨받음
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "trail_to_logs" {
  name = "write-soc-cloudtrail"
  role = aws_iam_role.trail_to_logs.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
      Resource = "${aws_cloudwatch_log_group.cloudtrail.arn}:*" # soc-cloudtrail 안의 스트림에만 씀
    }]
  })
}

resource "aws_cloudtrail" "this" {
  name                       = local.log_group_name # 추적 이름은 명세에 없어 로그 그룹과 같게 둠
  s3_bucket_name             = aws_s3_bucket.trail.id
  is_multi_region_trail      = true                                           # 기본값 false는 한 리전만 기록함
  cloud_watch_logs_group_arn = "${aws_cloudwatch_log_group.cloudtrail.arn}:*" # 추적은 끝에 :* 붙은 ARN을 받음
  cloud_watch_logs_role_arn  = aws_iam_role.trail_to_logs.arn

  depends_on = [ # 정책이 먼저 붙어 있어야 추적 만들 때 권한 확인 통과함
    aws_s3_bucket_policy.trail,
    aws_iam_role_policy.trail_to_logs,
  ]
}