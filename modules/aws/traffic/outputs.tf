output "logs_bucket_name" {
  description = "서울 통합 로그 S3 버킷 이름"
  value       = aws_s3_bucket.logs.bucket
}

output "logs_bucket_arn" {
  description = "서울 통합 로그 S3 버킷 ARN"
  value       = aws_s3_bucket.logs.arn
}

output "cloudtrail_name" {
  description = "CloudTrail 트레일 이름"
  value       = aws_cloudtrail.main.name
}

output "cloudtrail_arn" {
  description = "CloudTrail 트레일 ARN (validate-logs·보안 알림 규칙에서 사용)"
  value       = aws_cloudtrail.main.arn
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

output "health_check_alarm_id" {
  description = "알람용 Route 53 헬스체크 ID (⑤ us-east-1 CloudWatch 알람 HealthCheckStatus 차원 HealthCheckId)"
  value       = try(aws_route53_health_check.alarm[0].id, null)
}

output "health_check_failover_id" {
  description = "전환용 Route 53 헬스체크 ID (apex Primary 부착, 항상 disabled)"
  value       = try(aws_route53_health_check.failover[0].id, null)
}

output "dr_failover_active" {
  description = "현재 전환 상태 (true 면 apex → GCP)"
  value       = var.dr_failover_active
}
