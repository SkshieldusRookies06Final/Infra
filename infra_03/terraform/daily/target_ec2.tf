# 관제 대상 EC2 — 시스템 아키텍처 v7 (t3.small · 관제 대상 서버)
# 한 대에 Juice Shop · Fluent Bit · 수집 에이전트 · 리플레이 · GoTestWAF가 같이 있다.
# 이 파일은 서버와 Juice Shop 컨테이너까지만 만든다.
#
# 가져온 곳
#   - 인스턴스 · SSM 역할 · 부팅 스크립트: 기존 zoose-target/main.tf (기본 VPC → 관제 대상 VPC로 옮김)
#   - Juice Shop 컨테이너 격리 설정: G-12 target/juice-shop/docker-compose.yml
#   - IMDS hop limit 1: G-12 결정(컨테이너가 인스턴스 자격 증명을 못 받게)
#
# 아직 없는 것: 수집 에이전트 역할의 권한(로그 그룹 읽기 · 체크포인트 파일 하나 — G-03 명세 180행)

data "aws_ami" "ubuntu_2204" {
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }
}

resource "aws_security_group" "target_ec2" {
  name        = "zerolog-target-ec2-sg"
  description = "Juice Shop 3000 from target VPC (ALB) only"
  vpc_id      = aws_vpc.target.id

  # ALB가 같은 VPC에 있으므로 VPC 대역에서 오는 3000만 연다. SSH는 열지 않는다(SSM 사용).
  ingress {
    description = "Juice Shop from ALB"
    from_port   = 3000
    to_port     = 3000
    protocol    = "tcp"
    cidr_blocks = [var.target_vpc_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "zerolog-target-ec2-sg"
  }
}

resource "aws_iam_role" "target_ec2" {
  name = "zerolog-target-ec2-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "target_ec2_ssm" {
  role       = aws_iam_role.target_ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "target_ec2" {
  name = "zerolog-target-ec2-profile"
  role = aws_iam_role.target_ec2.name
}

resource "aws_instance" "target" {
  ami                    = data.aws_ami.ubuntu_2204.id
  instance_type          = var.target_instance_type
  subnet_id              = aws_subnet.target_public["d"].id
  vpc_security_group_ids = [aws_security_group.target_ec2.id]
  iam_instance_profile   = aws_iam_instance_profile.target_ec2.name

  # 기존 zoose-target과 같이 스팟으로 띄운다.
  instance_market_options {
    market_type = "spot"
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_size = 20
    volume_type = "gp3"
  }

  user_data_replace_on_change = true

  user_data = <<-USERDATA
    #!/bin/bash
    set -euxo pipefail

    fallocate -l 2G /swapfile
    chmod 600 /swapfile
    mkswap /swapfile
    swapon /swapfile

    apt-get update -y
    apt-get install -y docker.io docker-compose-v2 curl jq
    systemctl enable --now docker

    mkdir -p /opt/juice-shop /var/log/juice-shop
    # Juice Shop 이미지는 uid 65532로 돈다. root 소유 폴더면 접속 로그를 못 써서 바로 죽는다
    # (2026-12-29 첫 AWS 기동: EACCES /juice-shop/logs/access.log → 재시작 반복 → ALB 502)
    chown 65532:65532 /var/log/juice-shop

    cat > /opt/juice-shop/docker-compose.yml <<'COMPOSE'
    services:
      juice-shop:
        image: bkimminich/juice-shop:latest
        container_name: zerolog-juice-shop
        restart: unless-stopped
        ports:
          - "3000:3000"
        tmpfs:
          - /tmp
        security_opt:
          - no-new-privileges:true
        volumes:
          # Fluent Bit가 읽을 접속 로그 경로만 공유한다(인증서 · 에이전트 설정 · 체크포인트는 마운트 금지)
          - /var/log/juice-shop:/juice-shop/logs:rw
        mem_limit: 512m
        cpus: 0.5
    COMPOSE

    cd /opt/juice-shop
    docker compose up -d
  USERDATA

  tags = {
    Name = "zerolog-target-ec2"
  }

  depends_on = [aws_route_table_association.target_public]
}
