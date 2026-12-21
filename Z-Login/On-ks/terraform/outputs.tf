output "cluster_name" {
  value = aws_eks_cluster.main.name
}

output "cluster_endpoint" {
  value = aws_eks_cluster.main.endpoint
}

output "vpc_id" {
  value = aws_vpc.eks.id
}

output "public_subnet_ids" {
  value = aws_subnet.public[*].id
}
