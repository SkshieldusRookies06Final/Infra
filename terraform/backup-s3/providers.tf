terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.70"
    }
  }

  # 매일 지우는 환경(infra_03/terraform/daily)과 상태를 나눈다. 같은 키를 쓰면 백업 버킷이 삭제 대상이 된다.
  # 버킷 이름에 계정 번호가 들어 있어 여기에 적지 않는다(공개 저장소). 초기화할 때 준다:
  #   terraform init -backend-config="bucket=<상태 버킷 이름>"
  backend "s3" {
    key     = "persistent/backup-s3.tfstate"
    region  = "ap-northeast-2"
    encrypt = true
  }
}

provider "aws" {
  region = var.aws_region
}
