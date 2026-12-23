terraform {
  backend "s3" {
    bucket  = "zerolog-tfstate-805400277714-ap-northeast-2"
    key     = "eks/zerolog-eks/terraform.tfstate"
    region  = "ap-northeast-2"
    encrypt = true
  }
}
