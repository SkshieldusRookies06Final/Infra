data "aws_ami" "ubuntu_2404" {
  most_recent = true
  owners      = ["099720109477"] # Canonical
  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }
}

resource "aws_launch_template" "k3s_spot_lt" {
  name_prefix   = "${var.project_name}-k3s-"
  image_id      = data.aws_ami.ubuntu_2404.id
  instance_type = "r6i.xlarge"
  key_name      = var.key_pair_name

  iam_instance_profile {
    arn = aws_iam_instance_profile.k3s_node_profile.arn
  }

  vpc_security_group_ids = [aws_security_group.k3s_node_sg.id]

  block_device_mappings {
    device_name = "/dev/sda1"
    ebs {
      volume_size           = 120
      volume_type           = "gp3"
      iops                  = 4000
      throughput            = 250
      delete_on_termination = true
      encrypted             = true
    }
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "optional" # AWS Node Termination Handler IMDS 접근 허용
    http_put_response_hop_limit = 2
  }

  user_data = base64encode(<<-EOF
    #!/usr/bin/env bash
    set -euxo pipefail

    # 1. 커널 튜닝 (Elasticsearch mmap & CNI)
    cat << 'SYSCTL' > /etc/sysctl.d/99-zerolog.conf
    vm.max_map_count=262144
    vm.swappiness=1
    net.ipv4.ip_forward=1
    fs.inotify.max_user_watches=524288
    SYSCTL
    sysctl --system

    apt-get update -y
    apt-get install -y curl jq unzip

    # Ubuntu 24.04 공식 AWS CLI v2 설치
    if ! command -v aws >/dev/null 2>&1; then
      curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o /tmp/awscliv2.zip
      unzip -q /tmp/awscliv2.zip -d /tmp
      /tmp/aws/install --update
      rm -rf /tmp/aws /tmp/awscliv2.zip
    fi

    TOKEN=$(curl -sX PUT "http://169.254.169.254/latest/api/token" -H "X-aws-ec2-metadata-token-ttl-seconds: 21600")
    INSTANCE_ID=$(curl -sH "X-aws-ec2-metadata-token: $TOKEN" http://169.254.169.254/latest/meta-data/instance-id)
    PRIVATE_IP=$(curl -sH "X-aws-ec2-metadata-token: $TOKEN" http://169.254.169.254/latest/meta-data/local-ipv4)
    PUBLIC_IP=$(curl -sH "X-aws-ec2-metadata-token: $TOKEN" http://169.254.169.254/latest/meta-data/public-ipv4 || echo "$PRIVATE_IP")
    REGION="${var.aws_region}"

    # 2. 기존 실행 중인 K3s Server 노드 탐색 (min=1, max=2 역할 분기)
    SERVER_IP=$(aws ec2 describe-instances \
      --region "$REGION" \
      --filters "Name=tag:Project,Values=${var.project_name}" \
                "Name=tag:K3sRole,Values=server" \
                "Name=instance-state-name,Values=running" \
      --query "Reservations[].Instances[] | sort_by(@, &LaunchTime)[0].PrivateIpAddress" \
      --output text)

    if [ "$SERVER_IP" = "None" ] || [ -z "$SERVER_IP" ] || [ "$SERVER_IP" = "$PRIVATE_IP" ]; then
      aws ec2 create-tags --region "$REGION" --resources "$INSTANCE_ID" --tags Key=K3sRole,Value=server
      curl -sfL https://get.k3s.io | INSTALL_K3S_EXEC="server \
        --write-kubeconfig-mode 644 \
        --tls-san $PUBLIC_IP \
        --tls-san $PRIVATE_IP \
        --node-label node-role.zerolog/control=true" \
        K3S_TOKEN="${var.k3s_token}" sh -
    else
      aws ec2 create-tags --region "$REGION" --resources "$INSTANCE_ID" --tags Key=K3sRole,Value=agent
      until curl -sk "https://$SERVER_IP:6443/ping" >/dev/null 2>&1; do sleep 5; done
      curl -sfL https://get.k3s.io | K3S_URL="https://$SERVER_IP:6443" \
        K3S_TOKEN="${var.k3s_token}" \
        INSTALL_K3S_EXEC="agent --node-label node-role.zerolog/worker=true" sh -
    fi
  EOF
  )
}

resource "aws_autoscaling_group" "k3s_spot_asg" {
  name                      = "${var.project_name}-k3s-spot-asg"
  min_size                  = 1
  max_size                  = 2
  desired_capacity          = 1
  vpc_zone_identifier       = slice(data.aws_subnets.default.ids, 0, 2)
  target_group_arns         = [aws_lb_target_group.k3s_ingress_tg.arn]
  health_check_type         = "EC2"
  health_check_grace_period = 180

  mixed_instances_policy {
    instances_distribution {
      on_demand_base_capacity                  = 0
      on_demand_percentage_above_base_capacity = 0
      spot_allocation_strategy                 = "capacity-optimized"
    }

    launch_template {
      launch_template_specification {
        launch_template_id = aws_launch_template.k3s_spot_lt.id
        version            = "$Latest"
      }

      override {
        instance_type     = "r6i.xlarge"
        weighted_capacity = "1"
      }
      override {
        instance_type     = "r6i.large"
        weighted_capacity = "1"
      }
      override {
        instance_type     = "r6a.xlarge"
        weighted_capacity = "1"
      }
      override {
        instance_type     = "r5.xlarge"
        weighted_capacity = "1"
      }
    }
  }

  tag {
    key                 = "Name"
    value               = "${var.project_name}-k3s-node"
    propagate_at_launch = true
  }

  tag {
    key                 = "Project"
    value               = var.project_name
    propagate_at_launch = true
  }
}

output "alb_waf_endpoint" {
  value = "http://${aws_lb.soc_alb.dns_name}"
}

output "waf_log_group_name" {
  value = aws_cloudwatch_log_group.waf_logs.name
}

output "cloudtrail_log_group_name" {
  value = aws_cloudwatch_log_group.cloudtrail_logs.name
}

output "waf_soar_ipset_id" {
  value = aws_wafv2_ip_set.soar_blocklist.id
}
