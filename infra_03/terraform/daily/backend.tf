# 기존 G-03 브랜치와 같은 state 버킷 · 키를 쓴다.
# 같은 키로 apply하면 옛 구성(10.30 VPC)을 지우고 새 구성으로 바꾼다 — 매일 지우고 만드는 구조라 문제없다.
terraform {
  backend "s3" {
    bucket  = "zerolog-tfstate-805400277714-ap-northeast-2"
    key     = "eks/zerolog-eks/terraform.tfstate"
    region  = "ap-northeast-2"
    encrypt = true
  }
}
