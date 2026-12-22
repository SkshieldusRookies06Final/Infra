output "log_group_name" {
  description = "수집 에이전트 설정에 넣을 CloudTrail 로그 그룹 이름"
  value       = aws_cloudwatch_log_group.cloudtrail.name
}

output "log_group_arn" {
  description = "수집 에이전트 역할의 읽기 권한에 넣을 CloudTrail 로그 그룹 ARN"
  value       = aws_cloudwatch_log_group.cloudtrail.arn
}