# AWS 로 넘길 값: 고객 게이트웨이 IP (envs/aws-prod 버킷 tfvars 의 vpn_gcp_interface_ips)
output "ha_vpn_interface_ips" {
  description = "HA VPN 인터페이스 공인 IP [id 0, id 1] (AWS 연결 a ↔ 0, b ↔ 1)"
  # 목록 순서가 아니라 인터페이스 id 로 뽑음 → 순서가 바뀌어도 연결 a/b 짝이 어긋나지 않음
  # - id 가 비어 오면(null) 목록 위치로 대신함
  # - id 0·1 을 다 못 찾으면 null 대신 빈 목록 → AWS 쪽은 빈 목록이면 VPN 연결을 만들지 않음
  value = try([
    for id in ["0", "1"] : {
      for idx, i in google_compute_ha_vpn_gateway.this.vpn_interfaces :
      tostring(coalesce(i.id, idx)) => i.ip_address
    }[id]
  ], [])
}

output "ha_vpn_gateway_name" {
  value = google_compute_ha_vpn_gateway.this.name
}

output "router_name" {
  description = "BGP 상태 확인: gcloud compute routers get-status <이름> --region <리전>"
  value       = google_compute_router.this.name
}

output "tunnel_names" {
  value = [for k in sort(keys(google_compute_vpn_tunnel.this)) : google_compute_vpn_tunnel.this[k].name]
}

output "alert_policies" {
  description = "터널 다운 알림 정책 요약 (이름 → 기준값·지속시간·채널). 만들지 않은 정책은 빠짐. 루트 terraform test 확인용"
  value = merge(
    { for p in google_monitoring_alert_policy.vpn_all_tunnels_down : "all_tunnels_down" => {
      threshold = p.conditions[0].condition_threshold[0].threshold_value
      duration  = p.conditions[0].condition_threshold[0].duration
      channels  = p.notification_channels
    } },
    { for p in google_monitoring_alert_policy.vpn_redundancy_degraded : "redundancy_degraded" => {
      threshold = p.conditions[0].condition_threshold[0].threshold_value
      duration  = p.conditions[0].condition_threshold[0].duration
      channels  = p.notification_channels
    } },
  )
}
