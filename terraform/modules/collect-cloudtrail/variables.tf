variable "trail_bucket_force_destroy" {
  type        = bool
  description = "destroy 때 파일이 남아 있는 추적용 S3 버킷도 지울지 여부"
  default     = true
}