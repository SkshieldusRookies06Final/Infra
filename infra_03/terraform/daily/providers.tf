terraform {
  required_version = ">= 1.6.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.70"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = merge({
      Project   = var.project_name
      ManagedBy = "terraform"
      Story     = "G-03"
    }, var.extra_tags)
  }
}
