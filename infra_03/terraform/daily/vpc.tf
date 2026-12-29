# 관제 시스템 VPC — 시스템 아키텍처 v7 · 02_DevSpec [서브넷과 네트워크]
#
#   가용 영역 a : 퍼블릭 a (화면 ALB 다리)         · 프라이빗 a (EKS ENI 전용)
#   가용 영역 d : 퍼블릭 d (NAT · 수집 NLB · 화면 ALB) · 프라이빗 d (노드 · 파드, 공인 IP 없음)
#
# 퍼블릭/프라이빗을 가르는 것은 서브넷이 아니라 라우팅 테이블이다.
#   퍼블릭  : 0.0.0.0/0 → 인터넷 게이트웨이
#   프라이빗 : 0.0.0.0/0 → NAT 인스턴스 (nat.tf)

resource "aws_vpc" "control" {
  cidr_block           = var.control_vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${var.cluster_name}-vpc"
  }
}

resource "aws_internet_gateway" "control" {
  vpc_id = aws_vpc.control.id

  tags = {
    Name = "${var.cluster_name}-igw"
  }
}

# ---------- 퍼블릭 서브넷 ----------
# 태그 kubernetes.io/role/elb = 1 : LB 컨트롤러가 인터넷용 ALB · NLB를 둘 서브넷을 찾는 표시
locals {
  control_public = {
    a = { az = var.az_sub, cidr = var.control_public_a_cidr }
    d = { az = var.az_main, cidr = var.control_public_d_cidr }
  }
  control_private = {
    a = { az = var.az_sub, cidr = var.control_private_a_cidr }
    d = { az = var.az_main, cidr = var.control_private_d_cidr }
  }
}

resource "aws_subnet" "control_public" {
  for_each = local.control_public

  vpc_id                  = aws_vpc.control.id
  cidr_block              = each.value.cidr
  availability_zone       = each.value.az
  map_public_ip_on_launch = true # NAT 인스턴스가 공인 IP를 받는다

  tags = {
    Name                                        = "${var.cluster_name}-public-${each.key}"
    "kubernetes.io/cluster/${var.cluster_name}" = "shared"
    "kubernetes.io/role/elb"                    = "1"
  }
}

resource "aws_subnet" "control_private" {
  for_each = local.control_private

  vpc_id                  = aws_vpc.control.id
  cidr_block              = each.value.cidr
  availability_zone       = each.value.az
  map_public_ip_on_launch = false

  tags = {
    Name                                        = "${var.cluster_name}-private-${each.key}"
    "kubernetes.io/cluster/${var.cluster_name}" = "shared"
    "kubernetes.io/role/internal-elb"           = "1"
  }
}

# ---------- 라우팅 ----------
resource "aws_route_table" "control_public" {
  vpc_id = aws_vpc.control.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.control.id
  }

  tags = {
    Name = "${var.cluster_name}-public-rt"
  }
}

resource "aws_route_table_association" "control_public" {
  for_each = aws_subnet.control_public

  subnet_id      = each.value.id
  route_table_id = aws_route_table.control_public.id
}

resource "aws_route_table" "control_private" {
  vpc_id = aws_vpc.control.id

  route {
    cidr_block           = "0.0.0.0/0"
    network_interface_id = aws_instance.nat.primary_network_interface_id
  }

  tags = {
    Name = "${var.cluster_name}-private-rt"
  }
}

resource "aws_route_table_association" "control_private" {
  for_each = aws_subnet.control_private

  subnet_id      = each.value.id
  route_table_id = aws_route_table.control_private.id
}
