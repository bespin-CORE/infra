variable "bucket_suffix" {
  description = "전역 고유 S3 버킷 접미사"
  type        = string
  default     = "kdt5aws2"
}

variable "log_retention_days" {
  description = "서울 통합 로그 버킷 Prefix별 보관 일수"
  type        = map(number)
  default = {
    cloudtrail = 365
    alb        = 180
    vpc-flow   = 180
    cloudfront = 180
  }
}

variable "waf_log_retention_days" {
  description = "us-east-1 CloudFront WAF 로그 버킷 보관 일수"
  type        = number
  default     = 180
}

variable "notice_noncurrent_retention_days" {
  description = "us-east-1 503 정적 공지 페이지 버킷 이전 버전 보관 일수"
  type        = number
  default     = 30
}

variable "abort_incomplete_multipart_days" {
  description = "미완료 멀티파트 업로드 자동 정리 일수"
  type        = number
  default     = 7
}

variable "enable_waf_bucket" {
  description = "us-east-1 CloudFront WAF 전용 S3 버킷 생성 여부"
  type        = bool
  default     = true
}

variable "enable_notice_bucket" {
  description = "us-east-1 503 정적 공지 페이지 S3 버킷 생성 여부"
  type        = bool
  default     = true
}
