# 관제 대상 VPC — 시스템 아키텍처 v7 · 02_DevSpec [서브넷과 네트워크]
# 관제 시스템 VPC와 피어링하지 않는다. 수집 에이전트 · Fluent Bit는 인터넷으로 수집 NLB에 붙는다.
# Juice Shop 앞 ALB와 AWS WAF(Login-acl)는 G-12(target-waf)가 이 VPC의 퍼블릭 서브넷 a · d에 만든다.
#
# 기존 코드와의 차이: 기존에는 이 VPC가 없어서 Juice Shop이 기본 VPC(zoose-target)나
# EKS VPC(bootstrap.sh)에 들어갔다.

resource "aws_vpc" "target" {
  cidr_block           = var.target_vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "zerolog-target-vpc"
  }
}

resource "aws_internet_gateway" "target" {
  vpc_id = aws_vpc.target.id

  tags = {
    Name = "zerolog-target-igw"
  }
}

locals {
  target_public = {
    a = { az = var.az_sub, cidr = var.target_public_a_cidr }
    d = { az = var.az_main, cidr = var.target_public_d_cidr }
  }
}

resource "aws_subnet" "target_public" {
  for_each = local.target_public

  vpc_id                  = aws_vpc.target.id
  cidr_block              = each.value.cidr
  availability_zone       = each.value.az
  map_public_ip_on_launch = true

  tags = {
    Name = "zerolog-target-public-${each.key}"
  }
}

resource "aws_route_table" "target_public" {
  vpc_id = aws_vpc.target.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.target.id
  }

  tags = {
    Name = "zerolog-target-public-rt"
  }
}

resource "aws_route_table_association" "target_public" {
  for_each = aws_subnet.target_public

  subnet_id      = each.value.id
  route_table_id = aws_route_table.target_public.id
}
