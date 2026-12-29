# EKS — 시스템 아키텍처 v7 · 02_DevSpec [실행 환경]
# EKS 1.35 · 관리형 노드 그룹 2개(스팟 3대 · 온디맨드 기본 0대) · 노드는 프라이빗 d.
#
# 기존 G-03 eks.tf에서 바뀐 것
#   - 클러스터 서브넷: 퍼블릭 a·c·d → 프라이빗 d·a
#   - 노드 서브넷: 퍼블릭 d → 프라이빗 d (공인 IP 없음, NAT로 나감)
#   - 스팟 1대 → 3대, r8i-flex 추가, 온디맨드 그룹 추가
#   - 노드 역할에 LB 컨트롤러 · S3 권한 추가 (iam_node.tf)

# ---------- 클러스터 ----------
resource "aws_iam_role" "eks_cluster" {
  name = "${var.cluster_name}-cluster-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "eks.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "eks_cluster_policy" {
  role       = aws_iam_role.eks_cluster.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy"
}

resource "aws_eks_cluster" "main" {
  name     = var.cluster_name
  version  = var.kubernetes_version
  role_arn = aws_iam_role.eks_cluster.arn

  vpc_config {
    # EKS는 가용 영역이 다른 서브넷 둘을 요구한다 → 프라이빗 d · a (a는 ENI 전용)
    subnet_ids = [
      aws_subnet.control_private["d"].id,
      aws_subnet.control_private["a"].id,
    ]
    # 2026-12-28 결정: 공개 주소는 전체 공개(팀 노트북에서 kubectl · Terraform).
    # 노드는 프라이빗 주소로 붙는다.
    endpoint_public_access  = true
    endpoint_private_access = true
  }

  depends_on = [aws_iam_role_policy_attachment.eks_cluster_policy]
}

# ---------- 노드 Launch Template ----------
# 기존 그대로: 스팟 교체 때도 IMDSv2 hop limit 2가 자동 적용된다.
# (노드 역할 방식이라 파드가 IMDS로 노드 역할 자격 증명을 받아야 한다 — 2026-12-28 결정)
resource "aws_launch_template" "eks_node" {
  name_prefix = "${var.cluster_name}-node-"

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name = "${var.cluster_name}-node"
    }
  }
}

# ---------- 노드 그룹 ----------
resource "aws_eks_node_group" "spot" {
  cluster_name    = aws_eks_cluster.main.name
  node_group_name = "${var.cluster_name}-spot"
  node_role_arn   = aws_iam_role.eks_node.arn
  subnet_ids      = [aws_subnet.control_private["d"].id]

  capacity_type  = "SPOT"
  instance_types = var.spot_instance_types

  launch_template {
    id      = aws_launch_template.eks_node.id
    version = aws_launch_template.eks_node.latest_version
  }

  scaling_config {
    desired_size = var.spot_desired_size
    min_size     = 0
    max_size     = var.spot_desired_size + 1
  }

  update_config {
    max_unavailable = 1
  }

  # 노드가 이미지를 받으려면 NAT 경로가 먼저 있어야 한다.
  depends_on = [
    aws_iam_role_policy_attachment.node_worker,
    aws_iam_role_policy_attachment.node_cni,
    aws_iam_role_policy_attachment.node_ecr,
    aws_iam_role_policy_attachment.node_ebs_csi,
    aws_iam_role_policy_attachment.node_lbc,
    aws_iam_role_policy.node_s3_model_read,
    aws_route_table_association.control_private,
  ]
}

# 스팟이 모자랄 때 손으로 올리는 그룹(기본 0대 — G-26).
#   aws eks update-nodegroup-config --cluster-name zerolog-eks \
#     --nodegroup-name zerolog-eks-ondemand --scaling-config desiredSize=1
resource "aws_eks_node_group" "ondemand" {
  cluster_name    = aws_eks_cluster.main.name
  node_group_name = "${var.cluster_name}-ondemand"
  node_role_arn   = aws_iam_role.eks_node.arn
  subnet_ids      = [aws_subnet.control_private["d"].id]

  capacity_type  = "ON_DEMAND"
  instance_types = [var.ondemand_instance_type]

  launch_template {
    id      = aws_launch_template.eks_node.id
    version = aws_launch_template.eks_node.latest_version
  }

  scaling_config {
    desired_size = 0
    min_size     = 0
    max_size     = 3
  }

  # 손으로 올린 대수를 다음 apply가 0으로 되돌리지 않게 한다.
  lifecycle {
    ignore_changes = [scaling_config[0].desired_size]
  }

  depends_on = [
    aws_iam_role_policy_attachment.node_worker,
    aws_iam_role_policy_attachment.node_cni,
    aws_iam_role_policy_attachment.node_ecr,
    aws_iam_role_policy_attachment.node_ebs_csi,
    aws_iam_role_policy_attachment.node_lbc,
    aws_iam_role_policy.node_s3_model_read,
    aws_route_table_association.control_private,
  ]
}

# ---------- 애드온 ----------
# 기존 그대로: EBS CSI(상태 저장 파드의 gp3 볼륨). 권한은 노드 역할에 있다.
# VPC CNI를 관리형 추가 기능으로 두고 네트워크 정책 기능을 켠다.
# 이게 꺼져 있으면 NetworkPolicy(TH-17: 서비스는 게이트웨이에서만, ML은 알림에서만)가 아무것도 막지 않는다.
resource "aws_eks_addon" "vpc_cni" {
  cluster_name                = aws_eks_cluster.main.name
  addon_name                  = "vpc-cni"
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"
  configuration_values = jsonencode({
    enableNetworkPolicy = "true"
  })
}

resource "aws_eks_addon" "ebs_csi" {
  cluster_name = aws_eks_cluster.main.name
  addon_name   = "aws-ebs-csi-driver"

  depends_on = [aws_eks_node_group.spot]
}
