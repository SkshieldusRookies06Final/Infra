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

variable "admin_cidr" {
  type    = string
  default = "106.240.75.211/32"
}

variable "key_name" {
  type    = string
  default = "zerolog-soc-key"
}

data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

data "aws_ami" "ubuntu_2204" {
  most_recent = true
  owners      = ["099720109477"]
  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }
}

resource "aws_eip" "zoose_target_eip" {
  domain = "vpc"
  tags = {
    Name = "zoose-target-eip"
  }
}

resource "aws_iam_role" "zoose_ssm_role" {
  name = "zoose-target-ssm-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "zoose_ssm_core" {
  role       = aws_iam_role.zoose_ssm_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "zoose_ssm_profile" {
  name = "zoose-target-ssm-profile"
  role = aws_iam_role.zoose_ssm_role.name
}

resource "aws_security_group" "zoose_alb_sg" {
  name        = "zoose-target-alb-sg"
  description = "Allow HTTP from admin and Zoose Target EIP"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = [var.admin_cidr, "${aws_eip.zoose_target_eip.public_ip}/32"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_security_group" "zoose_ec2_sg" {
  name        = "zoose-target-ec2-sg"
  description = "Allow Juice Shop 3000 from ALB and SSH from admin"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    from_port       = 3000
    to_port         = 3000
    protocol        = "tcp"
    security_groups = [aws_security_group.zoose_alb_sg.id]
  }

  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.admin_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_instance" "zoose_target" {
  ami                         = data.aws_ami.ubuntu_2204.id
  instance_type               = "t3.small"
  subnet_id                   = data.aws_subnets.default.ids[0]
  vpc_security_group_ids      = [aws_security_group.zoose_ec2_sg.id]
  associate_public_ip_address = true
  key_name                    = var.key_name
  iam_instance_profile        = aws_iam_instance_profile.zoose_ssm_profile.name
  user_data_replace_on_change = true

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
usermod -aG docker ubuntu

mkdir -p /opt/zoose-target

cat << 'COMPOSE' > /opt/zoose-target/docker-compose.yml
services:
  juice-shop:
    image: bkimminich/juice-shop:latest
    container_name: zoose-juice-shop
    restart: unless-stopped
    ports:
      - "3000:3000"
COMPOSE

cd /opt/zoose-target
docker compose up -d
USERDATA

  tags = {
    Name = "zoose-target-t3-small"
  }
}

resource "aws_eip_association" "zoose_target_eip_assoc" {
  instance_id   = aws_instance.zoose_target.id
  allocation_id = aws_eip.zoose_target_eip.id
}

resource "aws_lb" "zoose_alb" {
  name               = "zoose-target-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.zoose_alb_sg.id]
  subnets            = slice(data.aws_subnets.default.ids, 0, 2)
}

resource "aws_lb_target_group" "zoose_tg" {
  name     = "zoose-target-tg"
  port     = 3000
  protocol = "HTTP"
  vpc_id   = data.aws_vpc.default.id

  health_check {
    path                = "/"
    port                = "3000"
    healthy_threshold   = 2
    unhealthy_threshold = 3
    interval            = 15
  }
}

resource "aws_lb_target_group_attachment" "zoose_tg_attach" {
  target_group_arn = aws_lb_target_group.zoose_tg.arn
  target_id        = aws_instance.zoose_target.id
  port             = 3000
}

resource "aws_lb_listener" "zoose_http" {
  load_balancer_arn = aws_lb.zoose_alb.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.zoose_tg.arn
  }
}

resource "aws_cloudwatch_log_group" "zoose_waf_logs" {
  name              = "aws-waf-logs-zoose-target"
  retention_in_days = 7
}

resource "aws_wafv2_ip_set" "soc_blocklist" {
  name               = "soc-blocklist"
  scope              = "REGIONAL"
  ip_address_version = "IPV4"
  addresses          = []
}

resource "aws_wafv2_web_acl" "zoose_waf" {
  name  = "Login-acl"
  scope = "REGIONAL"

  default_action {
    allow {}
  }

  rule {
    name     = "soc-blocklist-rule"
    priority = 0
    action {
      block {}
    }
    statement {
      ip_set_reference_statement {
        arn = aws_wafv2_ip_set.soc_blocklist.arn
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "SocBlocklistMetric"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "AWSManagedRulesCommonRuleSet"
    priority = 1
    override_action {
      count {}
    }
    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesCommonRuleSet"
        vendor_name = "AWS"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "CommonRuleSetMetric"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "AWSManagedRulesSQLiRuleSet"
    priority = 2
    override_action {
      count {}
    }
    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesSQLiRuleSet"
        vendor_name = "AWS"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "SQLiRuleSetMetric"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "AWSManagedRulesKnownBadInputsRuleSet"
    priority = 3
    override_action {
      count {}
    }
    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesKnownBadInputsRuleSet"
        vendor_name = "AWS"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "KnownBadInputsRuleSetMetric"
      sampled_requests_enabled   = true
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "LoginAclMetric"
    sampled_requests_enabled   = true
  }
}

resource "aws_wafv2_web_acl_association" "zoose_waf_assoc" {
  resource_arn = aws_lb.zoose_alb.arn
  web_acl_arn  = aws_wafv2_web_acl.zoose_waf.arn
}

resource "aws_wafv2_web_acl_logging_configuration" "zoose_waf_logging" {
  log_destination_configs = [aws_cloudwatch_log_group.zoose_waf_logs.arn]
  resource_arn            = aws_wafv2_web_acl.zoose_waf.arn
}

output "zoose_alb_url" {
  value = "http://${aws_lb.zoose_alb.dns_name}"
}

output "zoose_ec2_public_ip" {
  value = aws_eip.zoose_target_eip.public_ip
}

output "zoose_waf_log_group_name" {
  value = aws_cloudwatch_log_group.zoose_waf_logs.name
}

output "zoose_blocklist_ip_set_name" {
  value = aws_wafv2_ip_set.soc_blocklist.name
}
