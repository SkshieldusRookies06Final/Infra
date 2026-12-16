variable "aws_region" {
  type    = string
  default = "ap-northeast-2"
}

variable "backup_bucket_name" {
  type    = string
  default = "zerolog-backup-ap-northeast-2"
}

variable "backup_retention_days" {
  type    = number
  default = 45
}

data "aws_caller_identity" "current" {}

resource "aws_s3_bucket" "zerolog_backup" {
  bucket        = var.backup_bucket_name
  force_destroy = false

  lifecycle {
    prevent_destroy = true
  }

  tags = {
    Name    = var.backup_bucket_name
    Project = "zerolog"
    Story   = "G-10"
  }
}

resource "aws_s3_bucket_public_access_block" "zerolog_backup" {
  bucket                  = aws_s3_bucket.zerolog_backup.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "zerolog_backup" {
  bucket = aws_s3_bucket.zerolog_backup.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_versioning" "zerolog_backup" {
  bucket = aws_s3_bucket.zerolog_backup.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "zerolog_backup" {
  bucket = aws_s3_bucket.zerolog_backup.id

  rule {
    id     = "expire-old-snapshots"
    status = "Enabled"

    filter {
      prefix = "snapshots/"
    }

    expiration {
      days = var.backup_retention_days
    }
  }
}

resource "aws_s3_bucket_policy" "zerolog_backup" {
  bucket     = aws_s3_bucket.zerolog_backup.id
  depends_on = [aws_s3_bucket_public_access_block.zerolog_backup]

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource = [
          aws_s3_bucket.zerolog_backup.arn,
          "${aws_s3_bucket.zerolog_backup.arn}/*"
        ]
        Condition = {
          Bool = {
            "aws:SecureTransport" = "false"
          }
        }
      },
      {
        Sid       = "DenyExternalAccountAccess"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource = [
          aws_s3_bucket.zerolog_backup.arn,
          "${aws_s3_bucket.zerolog_backup.arn}/*"
        ]
        Condition = {
          StringNotEquals = {
            "aws:PrincipalAccount" = data.aws_caller_identity.current.account_id
          }
        }
      }
    ]
  })
}

output "backup_bucket_name" {
  value = aws_s3_bucket.zerolog_backup.bucket
}

output "backup_bucket_arn" {
  value = aws_s3_bucket.zerolog_backup.arn
}
