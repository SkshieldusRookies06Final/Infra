terraform {
  required_version = ">= 1.6.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.70" # 팀 다른 terraform이랑 같은 범위
    }
  }
}