terraform {
  required_version = ">= 1.5.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = "ap-northeast-2"
}

variable "target_vpc_id" {
  type    = string
  default = "vpc-0bafd65238c2e28e5"
}

variable "target_subnet_id" {
  type    = string
  default = "subnet-0983145ff6cdc768a"
}

data "aws_ami" "ubuntu_2204" {
  most_recent = true
  owners      = ["099720109477"]
  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }
}

resource "aws_iam_role" "juice_ssm_role" {
  name = "g12-juice-shop-ssm-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "juice_ssm_core" {
  role       = aws_iam_role.juice_ssm_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "juice_ssm_profile" {
  name = "g12-juice-shop-ssm-profile"
  role = aws_iam_role.juice_ssm_role.name
}

resource "aws_security_group" "juice_ec2_sg" {
  name        = "g12-juice-shop-ec2-sg"
  description = "Allow HTTP 80 and Juice Shop 3000"
  vpc_id      = var.target_vpc_id

  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    from_port   = 3000
    to_port     = 3000
    protocol    = "tcp"
    cidr_blocks = ["10.30.0.0/16"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_instance" "juice_shop" {
  ami                         = data.aws_ami.ubuntu_2204.id
  instance_type               = "t3.medium"
  subnet_id                   = var.target_subnet_id
  vpc_security_group_ids      = [aws_security_group.juice_ec2_sg.id]
  associate_public_ip_address = true
  iam_instance_profile        = aws_iam_instance_profile.juice_ssm_profile.name
  user_data_replace_on_change = true

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }

  root_block_device {
    volume_size = 20
    volume_type = "gp3"
  }

  user_data = <<-USERDATA
#!/bin/bash
set -euxo pipefail

apt-get update -y
apt-get install -y docker.io curl jq
systemctl enable --now docker

docker run -d \
  --name zoose-juice-shop \
  --restart unless-stopped \
  -p 80:3000 \
  -p 3000:3000 \
  bkimminich/juice-shop:latest
USERDATA

  tags = {
    Name = "zoose-juice-shop-t3-medium"
  }
}

output "juice_shop_instance_id" {
  value = aws_instance.juice_shop.id
}

output "juice_shop_public_ip" {
  value = aws_instance.juice_shop.public_ip
}
