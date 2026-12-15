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

variable "aws_k3s_soc_collector_host" {
  type    = string
  default = "3.36.126.79"
}

variable "aws_k3s_soc_collector_port" {
  type    = number
  default = 8889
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

resource "aws_security_group" "zoose_alb_sg" {
  name        = "zoose-target-alb-sg"
  description = "Allow HTTP to Zoose Target ALB"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    from_port   = 80
    to_port     = 80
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

resource "aws_security_group" "zoose_ec2_sg" {
  name        = "zoose-target-ec2-sg"
  description = "Allow traffic only from Zoose Target ALB"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    from_port       = 8080
    to_port         = 8080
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

# t3.small(2GB RAM) OOM 방지를 위한 2GB Swap 구성
fallocate -l 2G /swapfile
chmod 600 /swapfile
mkswap /swapfile
swapon /swapfile

apt-get update -y
apt-get install -y docker.io docker-compose-v2 curl jq
systemctl enable --now docker

mkdir -p /opt/zoose-target/modsec-logs /opt/zoose-target/fluent-bit
chmod 777 /opt/zoose-target/modsec-logs

cat << 'COMPOSE' > /opt/zoose-target/docker-compose.yml
services:
  juice-shop:
    image: bkimminich/juice-shop:latest
    container_name: zoose-juice-shop
    restart: unless-stopped
    expose:
      - "3000"

  modsecurity:
    image: owasp/modsecurity-crs:nginx-alpine
    container_name: zoose-modsecurity
    restart: unless-stopped
    depends_on:
      - juice-shop
    ports:
      - "8080:8080"
    environment:
      - PORT=8080
      - BACKEND=http://juice-shop:3000
      - PARANOIA=1
      - ANOMALY_INBOUND=5
      - ANOMALY_OUTBOUND=4
      - MODSEC_RULE_ENGINE=On
      - MODSEC_AUDIT_ENGINE=RelevantOnly
      - MODSEC_AUDIT_LOG_FORMAT=JSON
      - MODSEC_AUDIT_LOG=/var/log/modsecurity/audit.log
      - ACCESSLOG=/var/log/modsecurity/access.log
    volumes:
      - /opt/zoose-target/modsec-logs:/var/log/modsecurity

  fluent-bit:
    image: fluent/fluent-bit:3.2
    container_name: zoose-fluent-bit
    restart: unless-stopped
    depends_on:
      - modsecurity
    volumes:
      - /opt/zoose-target/modsec-logs:/var/log/modsecurity:ro
      - /opt/zoose-target/fluent-bit/fluent-bit.conf:/fluent-bit/etc/fluent-bit.conf:ro
      - /opt/zoose-target/fluent-bit/parsers.conf:/fluent-bit/etc/parsers.conf:ro
COMPOSE

cat << 'PARSERS' > /opt/zoose-target/fluent-bit/parsers.conf
[PARSER]
    Name        json_modsec
    Format      json
    Time_Keep   On
PARSERS

cat << 'FBCONF' > /opt/zoose-target/fluent-bit/fluent-bit.conf
[SERVICE]
    Flush         2
    Daemon        Off
    Log_Level     info
    Parsers_File  /fluent-bit/etc/parsers.conf

[INPUT]
    Name              tail
    Tag               modsec.audit
    Path              /var/log/modsecurity/audit.log
    Parser            json_modsec
    DB                /var/log/modsecurity/flb_audit.db
    Mem_Buf_Limit     10MB
    Skip_Long_Lines   On

[INPUT]
    Name              tail
    Tag               modsec.access
    Path              /var/log/modsecurity/access.log
    DB                /var/log/modsecurity/flb_access.db
    Mem_Buf_Limit     10MB

[FILTER]
    Name              modify
    Match             modsec.*
    Add               log_source modsecurity-waf
    Add               target_host zoose-t3-small

[OUTPUT]
    Name              http
    Match             modsec.*
    Host              ${var.aws_k3s_soc_collector_host}
    Port              ${var.aws_k3s_soc_collector_port}
    URI               /contentListener
    Format            json_lines
    Compress          gzip
    Header            X-Log-Source fluent-modsec-gzip
FBCONF

cd /opt/zoose-target
docker compose up -d
USERDATA

  tags = {
    Name = "zoose-target-t3-small"
  }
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
  port     = 8080
  protocol = "HTTP"
  vpc_id   = data.aws_vpc.default.id

  health_check {
    path                = "/"
    port                = "8080"
    healthy_threshold   = 2
    unhealthy_threshold = 3
    interval            = 15
  }
}

resource "aws_lb_target_group_attachment" "zoose_tg_attach" {
  target_group_arn = aws_lb_target_group.zoose_tg.arn
  target_id        = aws_instance.zoose_target.id
  port             = 8080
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

resource "aws_wafv2_web_acl" "zoose_waf" {
  name  = "Login-acl"
  scope = "REGIONAL"

  default_action {
    allow {}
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
    name     = "AWSManagedRulesLinuxRuleSet"
    priority = 3
    override_action {
      count {}
    }
    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesLinuxRuleSet"
        vendor_name = "AWS"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "LinuxRuleSetMetric"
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
  value = aws_instance.zoose_target.public_ip
}
