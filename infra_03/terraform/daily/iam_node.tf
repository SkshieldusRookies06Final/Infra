# 노드 역할 — IRSA 대신 노드 역할로 파드에 AWS 권한을 준다(2026-12-28 팀장 결정).
# 노드 위 모든 파드가 아래 권한을 쓸 수 있다(감수한 위험 — 위협 모델에 남긴다).

resource "aws_iam_role" "eks_node" {
  name = "${var.cluster_name}-node-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

# ---------- 노드가 기본으로 필요한 것 (기존 그대로) ----------
resource "aws_iam_role_policy_attachment" "node_worker" {
  role       = aws_iam_role.eks_node.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSWorkerNodePolicy"
}

resource "aws_iam_role_policy_attachment" "node_cni" {
  role       = aws_iam_role.eks_node.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy"
}

resource "aws_iam_role_policy_attachment" "node_ecr" {
  role       = aws_iam_role.eks_node.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
}

# ---------- EBS CSI (기존 그대로) ----------
resource "aws_iam_role_policy_attachment" "node_ebs_csi" {
  role       = aws_iam_role.eks_node.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEBSCSIDriverPolicy"
}

# ---------- LB 컨트롤러 (새로 추가) ----------
# 정책 내용은 컨트롤러 공식 저장소 v3.6.3의 docs/install/iam_policy.json 그대로다.
# 이게 없으면 Ingress(화면 ALB) · 서비스(수집 NLB)를 만들 때 권한 거부가 난다.
resource "aws_iam_policy" "lbc" {
  name   = "${var.cluster_name}-lbc-policy"
  policy = file("${path.module}/policies/lbc-iam-policy-v3.6.3.json")
}

resource "aws_iam_role_policy_attachment" "node_lbc" {
  role       = aws_iam_role.eks_node.name
  policy_arn = aws_iam_policy.lbc.arn
}

# ---------- S3: ML 모델 파일 읽기만 ----------
# 2026-12-29 팀장 결정: S3 전체(12/28)를 줄인다. G-10 TH-14 "백업 버킷을 읽고 쓰는 것은 백업용 역할뿐"에 맞춘다.
# 클러스터 안에서 S3를 쓰는 것은 ML 파드가 시작할 때 모델 파일을 받는 것 하나다(app/30-ml.yaml, aws s3 cp → GetObject).
# 백업 · 복원(G-10)은 down.sh가 운영자 PC의 자격으로 돌리므로 노드 역할이 필요 없다.
# tfstate 버킷과 다른 버킷은 노드 위 파드가 만질 수 없다.
variable "backup_bucket_name" {
  description = "백업 버킷 이름(G-10의 backup-s3가 만든다). ML 모델 파일을 이 버킷의 model_prefix 아래에 둔다"
  type        = string
  default     = "zerolog-backup-ap-northeast-2"
}

variable "model_prefix" {
  description = "ML 모델 파일을 두는 접두어. MODEL_S3_URI가 s3://<backup_bucket_name>/<model_prefix>... 이어야 받는다"
  type        = string
  default     = "ml/"
}

resource "aws_iam_role_policy" "node_s3_model_read" {
  name = "${var.cluster_name}-node-s3-model-read"
  role = aws_iam_role.eks_node.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "ReadMlModelOnly"
      Effect   = "Allow"
      Action   = ["s3:GetObject"]
      Resource = "arn:aws:s3:::${var.backup_bucket_name}/${var.model_prefix}*"
    }]
  })
}
