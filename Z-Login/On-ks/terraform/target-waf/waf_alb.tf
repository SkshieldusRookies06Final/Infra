variable "aws_region" {
  type    = string
  default = "ap-northeast-2"
}

variable "target_vpc_id" {
  type = string
}

variable "target_public_subnet_ids" {
  type        = list(string)
  description = "관제 대상 VPC(10.1.0.0/16) 퍼블릭 서브넷 d, a"
}

variable "target_ec2_id" {
  type = string
}

variable "allowed_alb_cidrs" {
  type        = list(string)
  description = "팀 공용 IP 및 관제 대상 EC2 공인 IP(/32)"
}

variable "collect_blocklist_rule_prefix" {
  type    = string
  default = "soc-blocklist"
}

variable "waf_log_group_name" {
  type    = string
  default = "aws-waf-logs-soc"
}

# --- ALB Security Group ---
resource "aws_security_group" "target_alb" {
  name        = "zerolog-target-alb-sg"
  description = "Target Juice Shop ALB"
  vpc_id      = var.target_vpc_id

  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = var.allowed_alb_cidrs
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# --- Target ALB (2 AZ) + Target Group (EC2:3000) ---
resource "aws_lb" "target_alb" {
  name               = "zerolog-target-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.target_alb.id]
  subnets            = var.target_public_subnet_ids
}

resource "aws_lb_target_group" "juice_shop" {
  name     = "zerolog-juice-shop-tg"
  port     = 3000
  protocol = "HTTP"
  vpc_id   = var.target_vpc_id

  health_check {
    path                = "/"
    healthy_threshold   = 2
    unhealthy_threshold = 2
    matcher             = "200"
  }
}

resource "aws_lb_target_group_attachment" "juice_shop" {
  target_group_arn = aws_lb_target_group.juice_shop.arn
  target_id        = var.target_ec2_id
  port             = 3000
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.target_alb.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.juice_shop.arn
  }
}

# --- AWS WAF Blocklist IP Set (PostgreSQL 차단 IP 목록과 별개) ---
resource "aws_wafv2_ip_set" "soc_blocklist" {
  name               = "${var.collect_blocklist_rule_prefix}-ipset"
  scope              = "REGIONAL"
  ip_address_version = "IPV4"
  addresses          = []
}

# --- AWS WAF Web ACL: Blocklist만 Block, 관리형 규칙 3종은 모두 Count ---
resource "aws_wafv2_web_acl" "target" {
  name  = "zerolog-target-webacl"
  scope = "REGIONAL"

  default_action {
    allow {}
  }

  rule {
    name     = "${var.collect_blocklist_rule_prefix}-ipv4"
    priority = 1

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
      metric_name                = "soc-blocklist-ipv4"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "aws-managed-common"
    priority = 10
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
      metric_name                = "aws-managed-common"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "aws-managed-sqli"
    priority = 20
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
      metric_name                = "aws-managed-sqli"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "aws-managed-known-bad-inputs"
    priority = 30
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
      metric_name                = "aws-managed-known-bad-inputs"
      sampled_requests_enabled   = true
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "zerolog-target-webacl"
    sampled_requests_enabled   = true
  }
}

resource "aws_wafv2_web_acl_association" "target_alb" {
  resource_arn = aws_lb.target_alb.arn
  web_acl_arn  = aws_wafv2_web_acl.target.arn
}

# --- WAF Log Group (7일 보관) & Logging 연결 ---
resource "aws_cloudwatch_log_group" "waf" {
  name              = var.waf_log_group_name
  retention_in_days = 7
}

resource "aws_wafv2_web_acl_logging_configuration" "target" {
  log_destination_configs = [aws_cloudwatch_log_group.waf.arn]
  resource_arn            = aws_wafv2_web_acl.target.arn
}

output "target_alb_dns" {
  value = aws_lb.target_alb.dns_name
}

output "web_acl_arn" {
  value = aws_wafv2_web_acl.target.arn
}
