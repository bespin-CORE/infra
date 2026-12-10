output "instance_name" {
  description = "Cloud SQL 인스턴스 이름 (gcloud sql users create --instance 에 사용)"
  value       = google_sql_database_instance.standby.name
}

output "connection_name" {
  description = "Cloud SQL 연결 이름 (<project>:<region>:<instance>)"
  value       = google_sql_database_instance.standby.connection_name
}

output "private_ip_address" {
  description = "Cloud SQL 사설 IP. GCP 시크릿의 접속 주소, AWS 관리 EC2 에서 VPN 경유 접속에 사용"
  value       = google_sql_database_instance.standby.private_ip_address
}

output "db_app_secret_id" {
  description = "앱 DB 계정 Secret Manager 항목 ID (ESO remoteRef.key)"
  value       = google_secret_manager_secret.db_app.secret_id
}

output "migration_job_id" {
  description = "DMS 이전 작업 ID (enable_dms = false 면 null). gcloud database-migration migration-jobs 에 사용"
  value       = one(google_database_migration_service_migration_job.this[*].migration_job_id)
}

output "alert_policies" {
  description = "DMS 복제 지연 알림 정책 요약 (기준값·지속시간·채널). 만들지 않으면 빈 map. 루트 terraform test 확인용"
  value = { for p in google_monitoring_alert_policy.replication_lag : "replication_lag" => {
    threshold = p.conditions[0].condition_threshold[0].threshold_value
    duration  = p.conditions[0].condition_threshold[0].duration
    channels  = p.notification_channels
  } }
}
