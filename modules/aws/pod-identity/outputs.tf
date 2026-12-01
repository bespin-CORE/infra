# =============================================================================
# modules/aws/pod-identity/outputs.tf — Pod Identity 역할 ARN 출력 (db_backup 은 GCP WIF 로 전달)
# =============================================================================

output "role_arns" {
  description = "Pod Identity 역할 ARN 6종"
  value       = { for k, v in aws_iam_role.this : k => v.arn }
}

output "db_backup_role_arn" {
  description = "GCP modules/gcp/db 의 AWS WIF 신뢰 대상"
  value       = aws_iam_role.this["db_backup"].arn
}
