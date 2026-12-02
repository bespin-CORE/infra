output "logs_bucket_name" {
  description = "서울 통합 로그 S3 버킷 이름"
  value       = aws_s3_bucket.logs.bucket
}

output "logs_bucket_arn" {
  description = "서울 통합 로그 S3 버킷 ARN"
  value       = aws_s3_bucket.logs.arn
}

output "waf_logs_bucket_name" {
  description = "us-east-1 CloudFront WAF 로그 S3 버킷 이름"
  value       = try(aws_s3_bucket.waf_logs[0].bucket, null)
}

output "waf_logs_bucket_arn" {
  description = "us-east-1 CloudFront WAF 로그 S3 버킷 ARN"
  value       = try(aws_s3_bucket.waf_logs[0].arn, null)
}

output "notice_bucket_name" {
  description = "us-east-1 503 정적 공지 페이지 S3 버킷 이름"
  value       = try(aws_s3_bucket.notice[0].bucket, null)
}

output "notice_bucket_arn" {
  description = "us-east-1 503 정적 공지 페이지 S3 버킷 ARN"
  value       = try(aws_s3_bucket.notice[0].arn, null)
}
