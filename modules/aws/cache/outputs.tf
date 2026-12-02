output "replication_group_id" {
  description = "복제 그룹 ID"
  value       = aws_elasticache_replication_group.this.id
}

output "replication_group_arn" {
  description = "복제 그룹 ARN"
  value       = aws_elasticache_replication_group.this.arn
}

output "primary_endpoint_address" {
  description = "기본 엔드포인트 (쓰기). 앱 spring.data.redis.host에 사용"
  value       = aws_elasticache_replication_group.this.primary_endpoint_address
}

output "reader_endpoint_address" {
  description = "읽기 엔드포인트"
  value       = aws_elasticache_replication_group.this.reader_endpoint_address
}

output "port" {
  description = "Valkey 포트"
  value       = var.port
}

output "node_ids" {
  description = "노드(캐시 클러스터) ID 목록"
  value       = local.node_ids
}

output "security_group_id" {
  description = "Valkey 보안 그룹 ID"
  value       = aws_security_group.this.id
}

output "parameter_group_name" {
  description = "파라미터 그룹 이름"
  value       = aws_elasticache_parameter_group.this.name
}

output "secret_arn" {
  description = "접속 정보 시크릿 ARN. ESO Pod Identity 권한 범위에 사용"
  value       = aws_secretsmanager_secret.this.arn
}

output "slowlog_log_group_name" {
  description = "슬로 로그 그룹 이름"
  value       = aws_cloudwatch_log_group.slowlog.name
}
