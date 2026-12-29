# NAT 인스턴스 — 시스템 아키텍처 v7 ⑩
# 프라이빗 d의 노드가 이 길로 밖에 나간다: ECR 이미지 받기 · S3 백업 · OpenAI API(보고·검증 서비스만).
# NAT 게이트웨이 대신 t4g.nano 한 대(2026-12-28 팀장 결정: Amazon Linux 2023 + 부팅 스크립트).
#
# 한 대뿐이라 이 인스턴스가 멈추면 노드가 이미지를 못 받는다(감수한 위험).

# t4g는 ARM(Graviton)이라 arm64 이미지를 고른다.
data "aws_ssm_parameter" "al2023_arm64" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
}

resource "aws_security_group" "nat" {
  name        = "${var.cluster_name}-nat-sg"
  description = "NAT instance: allow from control VPC only"
  vpc_id      = aws_vpc.control.id

  ingress {
    description = "traffic from control VPC to be NATed"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = [var.control_vpc_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.cluster_name}-nat-sg"
  }
}

# 접속은 SSH 키 없이 Session Manager로만 한다.
resource "aws_iam_role" "nat" {
  name = "${var.cluster_name}-nat-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "nat_ssm" {
  role       = aws_iam_role.nat.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "nat" {
  name = "${var.cluster_name}-nat-profile"
  role = aws_iam_role.nat.name
}

resource "aws_instance" "nat" {
  ami                    = data.aws_ssm_parameter.al2023_arm64.value
  instance_type          = var.nat_instance_type
  subnet_id              = aws_subnet.control_public["d"].id
  vpc_security_group_ids = [aws_security_group.nat.id]
  iam_instance_profile   = aws_iam_instance_profile.nat.name

  # 자기 주소가 아닌 트래픽을 대신 내보내려면 꺼야 한다.
  source_dest_check = false

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  # 0) 스왑 1GB를 먼저 만든다 — t4g.nano(0.5GB)는 dnf가 저장소 목록(약 95MB)을 읽다가 메모리가 모자라
  #    강제 종료된다(2026-12-29 첫 AWS 기동에서 확인: "Killed dnf install" → 노드가 합류하지 못함)
  # 1) iptables 서비스를 켠다(기본 규칙이 FORWARD를 막으므로 먼저 켜고 지운다)
  # 2) IP 포워딩을 켠다
  # 3) VPC에서 온 것을 이 인스턴스 주소로 바꿔 내보낸다(MASQUERADE)
  # 4) 재부팅해도 남도록 저장한다
  user_data = <<-EOF
    #!/bin/bash
    set -euxo pipefail
    dd if=/dev/zero of=/swapfile bs=1M count=1024
    chmod 600 /swapfile
    mkswap /swapfile
    swapon /swapfile
    echo "/swapfile swap swap defaults 0 0" >> /etc/fstab
    dnf install -y iptables-services
    systemctl enable --now iptables

    echo "net.ipv4.ip_forward = 1" > /etc/sysctl.d/90-nat.conf
    sysctl --system

    IFACE="$(ip route show default | awk '{print $5; exit}')"
    iptables -F FORWARD
    iptables -t nat -A POSTROUTING -o "$IFACE" -s ${var.control_vpc_cidr} -j MASQUERADE
    iptables-save > /etc/sysconfig/iptables
  EOF

  user_data_replace_on_change = true

  tags = {
    Name = "${var.cluster_name}-nat"
  }

  depends_on = [aws_route_table_association.control_public]
}
