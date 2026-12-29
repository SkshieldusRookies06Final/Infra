# 상시 자원 — 매일 지우지 않는다. 한 번 apply하고 프로젝트 끝(02/02 뒤)에 지운다.
#   - 관제 화면 자체 서명 인증서(ACM)          G-03 · G-10 151행 "매일의 삭제 묶음에서 뺀다"
#   - 서비스 이미지 저장소(ECR)                 ecr.tf — 매일 지우면 아침마다 이미지를 다시 올려야 한다
# 백업 버킷(zerolog-backup-ap-northeast-2)은 G-10의 backup-s3가 이미 만들었다(따로 둔다).
#
# 매일 apply/destroy 하는 ../daily 와 state를 나눈다(같은 버킷 · 다른 키).

terraform {
  required_version = ">= 1.6.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.70"
    }
  }
  backend "s3" {
    bucket  = "zerolog-tfstate-805400277714-ap-northeast-2"
    key     = "persistent/terraform.tfstate"
    region  = "ap-northeast-2"
    encrypt = true
  }
}

variable "aws_region" {
  type    = string
  default = "ap-northeast-2"
}

variable "ui_cert_dir" {
  type        = string
  description = "scripts/make_ui_cert.sh 로 만든 폴더(ui.crt · ui.key). 팀 드라이브 경로"
}

provider "aws" {
  region = var.aws_region
  default_tags {
    tags = {
      Project   = "zerolog-soc"
      ManagedBy = "terraform"
      Lifecycle = "persistent"
    }
  }
}

# ---------- 관제 화면 인증서 ----------
resource "aws_acm_certificate" "ui" {
  certificate_body = file("${var.ui_cert_dir}/ui.crt")
  private_key      = file("${var.ui_cert_dir}/ui.key")

  tags = {
    Name = "zerolog-console-self-signed"
  }

  lifecycle {
    prevent_destroy = true
  }
}

output "ui_certificate_arn" {
  description = "화면 Ingress의 alb.ingress.kubernetes.io/certificate-arn 에 넣는다(deploy 스크립트가 읽는다)"
  value       = aws_acm_certificate.ui.arn
}
