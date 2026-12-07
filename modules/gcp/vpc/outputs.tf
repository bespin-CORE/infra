output "network_id" {
  description = "VPC ID (projects/<p>/global/networks/<name>)"
  value       = google_compute_network.this.id
}

output "network_name" {
  value = google_compute_network.this.name
}

output "network_self_link" {
  description = "vpn·gke·db 모듈 입력용"
  value       = google_compute_network.this.self_link
}

output "app_subnet_id" {
  value = google_compute_subnetwork.app.id
}

output "app_subnet_self_link" {
  description = "gke 모듈 입력용"
  value       = google_compute_subnetwork.app.self_link
}

output "app_subnet_cidr" {
  value = google_compute_subnetwork.app.ip_cidr_range
}

output "gke_pods_range_name" {
  description = "gke ip_allocation_policy.cluster_secondary_range_name"
  value       = "pods"
}

output "gke_services_range_name" {
  description = "gke ip_allocation_policy.services_secondary_range_name. null 이면 GKE 기본 서비스 대역"
  value       = var.gke_services_cidr == null ? null : "services"
}

output "mgmt_subnet_cidr" {
  description = "gke master_authorized_networks 에 넣을 관리 VM 대역"
  value       = google_compute_subnetwork.mgmt.ip_cidr_range
}

output "psa_cidr" {
  description = "AWS 로 넘길 값 (RDS SG 3306 허용·VPN 라우팅). envs/aws-prod tfvars 로만 전달"
  value       = var.psa_cidr
}

# Cloud SQL 은 피어링 연결이 생긴 뒤 만들어야 함 → db 모듈이 이 출력을 받으면 순서가 보장됨
output "psa_connection_id" {
  description = "db 모듈 입력용 (Cloud SQL 이 PSA 연결 이후 생성되도록 의존성 전달)"
  value       = google_service_networking_connection.psa.id
}

output "nat_router_name" {
  value = google_compute_router.nat.name
}

output "mgmt_vm_name" {
  description = "관리 VM 이름 (gcloud compute ssh --tunnel-through-iap)"
  value       = var.enable_mgmt_vm ? google_compute_instance.mgmt[0].name : null
}

output "mgmt_vm_zone" {
  value = var.enable_mgmt_vm ? google_compute_instance.mgmt[0].zone : null
}
