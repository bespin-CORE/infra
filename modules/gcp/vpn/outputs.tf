# AWS 로 넘길 값: 고객 게이트웨이 IP (envs/aws-prod 버킷 tfvars 의 vpn_gcp_interface_ips)
output "ha_vpn_interface_ips" {
  description = "HA VPN 인터페이스 0·1 공인 IP (순서 유지)"
  value       = [for i in google_compute_ha_vpn_gateway.this.vpn_interfaces : i.ip_address]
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
