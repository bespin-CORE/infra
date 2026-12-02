output "instance_identifier" {
  description = "RDS 인스턴스 식별자"
  value       = aws_db_instance.primary.identifier
}

output "instance_arn" {
  description = "RDS 인스턴스 ARN"
  value       = aws_db_instance.primary.arn
}

output "address" {
  description = "RDS 엔드포인트 주소 (포트 제외). 앱 MYSQL_URL에 사용"
  value       = aws_db_instance.primary.address
}

output "port" {
  description = "RDS 포트"
  value       = aws_db_instance.primary.port
}

output "security_group_id" {
  description = "RDS 보안 그룹 ID"
  value       = local.security_group_id
}

output "subnet_group_name" {
  description = "DB 서브넷 그룹 이름"
  value       = aws_db_subnet_group.this.name
}

output "parameter_group_name" {
  description = "DB 파라미터 그룹 이름"
  value       = aws_db_parameter_group.this.name
}

output "master_user_secret_arn" {
  description = "RDS가 관리하는 마스터 암호 시크릿 ARN (manage_master_user_password = false면 null)"
  value       = try(aws_db_instance.primary.master_user_secret[0].secret_arn, null)
}

output "secret_arns" {
  description = "시크릿 항목 ARN (이름 → ARN). ESO Pod Identity 권한 범위에 사용"
  value       = { for k, s in aws_secretsmanager_secret.this : k => s.arn }
}

output "error_log_group_name" {
  description = "에러 로그 그룹 이름"
  value       = aws_cloudwatch_log_group.error.name
}

output "slowquery_log_group_name" {
  description = "슬로 쿼리 로그 그룹 이름"
  value       = aws_cloudwatch_log_group.slowquery.name
}
