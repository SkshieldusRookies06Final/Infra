# ---------- 관제 시스템 ----------
output "cluster_name" {
  value = aws_eks_cluster.main.name
}

output "cluster_endpoint" {
  value = aws_eks_cluster.main.endpoint
}

output "control_vpc_id" {
  value = aws_vpc.control.id
}

output "control_public_subnet_ids" {
  description = "퍼블릭 d · a — 화면 ALB · 수집 NLB(d) 자리"
  value       = [aws_subnet.control_public["d"].id, aws_subnet.control_public["a"].id]
}

output "control_private_subnet_ids" {
  value = [aws_subnet.control_private["d"].id, aws_subnet.control_private["a"].id]
}

output "nat_instance_id" {
  value = aws_instance.nat.id
}

output "nat_public_ip" {
  description = "노드가 밖으로 나갈 때 쓰는 주소(매일 바뀜)"
  value       = aws_instance.nat.public_ip
}

# ---------- 관제 대상 — G-12 target-waf의 입력 변수와 이름을 맞췄다 ----------
output "target_vpc_id" {
  value = aws_vpc.target.id
}

output "target_public_subnet_ids" {
  description = "관제 대상 VPC 퍼블릭 d · a"
  value       = [aws_subnet.target_public["d"].id, aws_subnet.target_public["a"].id]
}

output "target_ec2_id" {
  value = aws_instance.target.id
}

output "target_alb_dns" {
  description = "Juice Shop 앞 ALB (G-12)"
  value       = module.target_waf.target_alb_dns
}

output "cloudtrail_log_group_name" {
  value = module.collect_cloudtrail.log_group_name
}

output "target_ec2_public_ip" {
  description = "수집 NLB 허용 주소 · Juice Shop ALB 허용 주소(allowed_alb_cidrs)에 /32로 넣는다(매일 바뀜)"
  value       = aws_instance.target.public_ip
}
