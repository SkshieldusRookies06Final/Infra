# 서비스 이미지 저장소(ECR) — 상시. 이름은 zerolog/<서비스>.
#   태그는 git-<짧은 sha>(G-11 ADR-161) — 같은 태그를 덮어쓰지 못하게 IMMUTABLE.
#   노드 역할에 AmazonEC2ContainerRegistryReadOnly가 있어 받기는 따로 권한이 필요 없다(terraform/daily/iam_node.tf).
#   올리는 권한(GitHub Actions OIDC 역할)은 G-11 담당이 붙인다.

variable "ecr_repositories" {
  type = list(string)
  default = [
    "gateway", "web", "auth", "search", "alert", "report", "ml", # 앱 계층
    "nifi", "detect-job",                                        # 데이터 계층
  ]
}

resource "aws_ecr_repository" "svc" {
  for_each             = toset(var.ecr_repositories)
  name                 = "zerolog/${each.value}"
  image_tag_mutability = "IMMUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }
  encryption_configuration {
    encryption_type = "AES256"
  }
}

# 오래된 이미지 정리: 서비스마다 최근 20개만 남긴다(저장 요금)
resource "aws_ecr_lifecycle_policy" "svc" {
  for_each   = aws_ecr_repository.svc
  repository = each.value.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "keep last 20"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 20
      }
      action = { type = "expire" }
    }]
  })
}

output "ecr_registry" {
  description = "이미지 주소 앞부분 — up.sh · build_images.sh의 ECR 값"
  value       = split("/", aws_ecr_repository.svc["gateway"].repository_url)[0]
}
