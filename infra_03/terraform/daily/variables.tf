# 기존 variables.tf의 K3s 시절 변수(admin_cidr · key_pair_name · k3s_token)는 지웠다.
# 값은 기본 설계서(02_DevSpec) · 시스템 아키텍처 v7 · 2026-12-28 팀장 결정 기준이다.

variable "aws_region" {
  type    = string
  default = "ap-northeast-2"
}

variable "project_name" {
  type    = string
  default = "zerolog-soc"
}

variable "cluster_name" {
  type    = string
  default = "zerolog-eks"
}

variable "kubernetes_version" {
  type    = string
  default = "1.35"
}

variable "extra_tags" {
  type    = map(string)
  default = {}
}

# ---------- 가용 영역 ----------
# 노드 · NAT · NLB는 d에 둔다. a는 화면 ALB 다리와 EKS ENI 자리다.
variable "az_main" {
  type    = string
  default = "ap-northeast-2d"
}

variable "az_sub" {
  type    = string
  default = "ap-northeast-2a"
}

# ---------- 관제 시스템 VPC ----------
variable "control_vpc_cidr" {
  type    = string
  default = "10.0.0.0/16"
}

variable "control_public_a_cidr" {
  type        = string
  default     = "10.0.0.0/24"
  description = "퍼블릭 a — 화면 ALB 다리"
}

variable "control_public_d_cidr" {
  type        = string
  default     = "10.0.1.0/24"
  description = "퍼블릭 d — NAT 인스턴스 · 수집 NLB · 화면 ALB"
}

variable "control_private_a_cidr" {
  type        = string
  default     = "10.0.10.0/24"
  description = "프라이빗 a — EKS ENI 전용(노드 없음)"
}

variable "control_private_d_cidr" {
  type        = string
  default     = "10.0.11.0/24"
  description = "프라이빗 d — 노드 · 파드(공인 IP 없음)"
}

# ---------- 관제 대상 VPC ----------
variable "target_vpc_cidr" {
  type    = string
  default = "10.1.0.0/16"
}

variable "target_public_a_cidr" {
  type    = string
  default = "10.1.0.0/24"
}

variable "target_public_d_cidr" {
  type    = string
  default = "10.1.1.0/24"
}

# ---------- NAT 인스턴스 ----------
variable "nat_instance_type" {
  type    = string
  default = "t4g.nano"
}

# ---------- 노드 그룹 ----------
# 같은 그룹 안의 유형은 vCPU · 메모리가 같아야 한다(모두 4 vCPU · 32GiB).
variable "spot_instance_types" {
  type    = list(string)
  default = ["r6i.xlarge", "r5.xlarge", "r8i-flex.xlarge"]
}

variable "spot_desired_size" {
  type    = number
  default = 3
}

variable "ondemand_instance_type" {
  type    = string
  default = "r6i.xlarge"
}

# ---------- 관제 대상 EC2 ----------
variable "target_instance_type" {
  type    = string
  default = "t3.small"
}
