variable "aws_region" {
  type    = string
  default = "ap-northeast-2"
}

variable "project_name" {
  type    = string
  default = "zerolog-soc"
}

variable "admin_cidr" {
  type        = string
  description = "SSH(22), K3s API(6443), NiFi(8090) 접근을 허용할 관리자 공인 IP CIDR"
}

variable "key_pair_name" {
  type        = string
  description = "AWS EC2 KeyPair 이름"
}

variable "k3s_token" {
  type        = string
  sensitive   = true
  description = "K3s 클러스터 노드 조인용 시크릿 토큰"
}

variable "extra_tags" {
  type    = map(string)
  default = {}
}
