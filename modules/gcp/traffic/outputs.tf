# =============================================================================
# modules/gcp/traffic/outputs.tf — ① 파트(Route 53) 전달값 및 LB 상태 출력
# =============================================================================

output "lb_ip_address" {
  description = "GCP 외부 HTTPS LB 전역 고정 IP (① 파트 Route 53 Secondary 레코드 대상)"
  value       = google_compute_global_address.lb.address
}

output "cert_dns_auth_records" {
  description = "Certificate Manager DNS 인증용 CNAME 레코드 (① 파트 Route 53 에 등록해야 인증서 발급 완료)"
  value = {
    for key, auth in google_certificate_manager_dns_authorization.this :
    local.cert_domain_map[key] => {
      name = auth.dns_resource_record[0].name
      type = auth.dns_resource_record[0].type
      data = auth.dns_resource_record[0].data
    }
  }
}

output "cert_id" {
  description = "Certificate Manager 인증서 리소스 ID"
  value       = google_certificate_manager_certificate.this.id
}

output "cert_map_id" {
  description = "Certificate Manager Certificate Map ID"
  value       = google_certificate_manager_certificate_map.this.id
}

output "notice_bucket_name" {
  description = "정적 공지 페이지 GCS 버킷 이름"
  value       = google_storage_bucket.notice.name
}

output "notice_backend_bucket_id" {
  description = "공지 페이지 Backend Bucket ID"
  value       = google_compute_backend_bucket.notice.id
}

output "backend_service_id" {
  description = "GKE WEB NEG 백엔드 서비스 ID (Phase 1 에서는 null)"
  value       = var.enable_app_backend ? google_compute_backend_service.app[0].id : null
}

output "url_map_id" {
  description = "HTTPS LB URL 맵 ID"
  value       = google_compute_url_map.https.id
}

output "serving_target" {
  description = "현재 HTTPS LB 기본 서빙 대상 (notice 또는 app)"
  value       = (var.enable_app_backend && var.serve_app) ? "app" : "notice"
}

output "armor_policy_id" {
  description = "Cloud Armor 보안 정책 ID (enable_armor = false 면 null)"
  value       = one(google_compute_security_policy.armor[*].id)
}

output "armor_mode" {
  description = "Cloud Armor 동작 모드 (preview / enforce, enable_armor = false 면 null)"
  value       = var.enable_armor ? var.armor_mode : null
}

output "uptime_check_id" {
  description = "dr.<domain> 앱 Uptime Check ID (enable_uptime_check = false 거나 Phase 1 이면 null)"
  value       = one(google_monitoring_uptime_check_config.app[*].uptime_check_id)
}

output "alert_policies" {
  description = "Uptime Check 실패 알림 정책 요약 (기준값·지속시간·채널). 만들지 않으면 빈 map. 루트 terraform test 확인용"
  value = { for p in google_monitoring_alert_policy.uptime_app : "uptime_app" => {
    threshold = p.conditions[0].condition_threshold[0].threshold_value
    duration  = p.conditions[0].condition_threshold[0].duration
    channels  = p.notification_channels
  } }
}
