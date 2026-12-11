# =============================================================================
# envs/gcp-prod — 루트 출력값
# - 규칙: 모듈 출력은 "<모듈>_<출력>" 형식으로 다시 내보냄 (예: registry_repository_url, vpc_network_id)
#   → 후속 PR 에서 모듈을 붙일 때 이 형식으로 추가
# - public 레포이므로 출력값을 PR·이슈에 붙여 넣지 않음
# =============================================================================

# 이름 접두사 (<project>-gcp-<env>) — 리소스 이름 확인용
output "naming_prefix" {
  description = "GCP 리소스 이름 접두사"
  value       = module.naming.prefix
}

# provider default_labels 로 붙는 공통 라벨 9개 — 라벨 검증용
output "naming_default_labels" {
  description = "provider default_labels 로 붙는 공통 라벨"
  value       = module.naming.default_labels
}

# 현재 plan/apply 가 어느 Phase 인지 확인용 (변수를 참조해 tflint 미사용 변수 경고도 방지)
output "enable_cluster_resources" {
  description = "GKE 클러스터 의존 리소스 생성 여부 (Phase)"
  value       = var.enable_cluster_resources
}

# -----------------------------------------------------------------------------
# modules/gcp/registry — bespin-CORE/app CI 설정값 (실제 값은 프로젝트 ID 포함 → PR·이슈에 붙이지 않음)
# -----------------------------------------------------------------------------

# 레포지토리 ID
output "registry_repository_id" {
  value = module.registry.repository_id
}

# 이미지 경로 접두사 → app CI 의 이미지 이름, GKE 매니페스트 image 값
output "registry_repository_url" {
  value = module.registry.repository_url
}

# app CI google-github-actions/auth 의 service_account 값
output "registry_ci_push_sa_email" {
  value = module.registry.ci_push_sa_email
}

# -----------------------------------------------------------------------------
# modules/gcp/vpc
# -----------------------------------------------------------------------------

output "vpc_network_id" {
  value = module.vpc.network_id
}

output "vpc_network_self_link" {
  value = module.vpc.network_self_link
}

output "vpc_app_subnet_self_link" {
  value = module.vpc.app_subnet_self_link
}

output "vpc_gke_pods_range_name" {
  value = module.vpc.gke_pods_range_name
}

output "vpc_gke_services_range_name" {
  value = module.vpc.gke_services_range_name
}

output "vpc_mgmt_subnet_cidr" {
  value = module.vpc.mgmt_subnet_cidr
}

# AWS 로 넘길 값: envs/aws-prod tfvars 의 GCP PSA 대역 (RDS SG 3306·VPN 라우팅)
output "vpc_psa_cidr" {
  value = module.vpc.psa_cidr
}

output "vpc_psa_connection_id" {
  value = module.vpc.psa_connection_id
}

output "vpc_mgmt_vm_name" {
  value = module.vpc.mgmt_vm_name
}

output "vpc_mgmt_vm_zone" {
  value = module.vpc.mgmt_vm_zone
}

# -----------------------------------------------------------------------------
# modules/gcp/vpn
# -----------------------------------------------------------------------------

# AWS 로 넘길 값: envs/aws-prod 버킷 tfvars 의 vpn_gcp_interface_ips
output "vpn_ha_vpn_interface_ips" {
  value = module.vpn.ha_vpn_interface_ips
}

output "vpn_router_name" {
  value = module.vpn.router_name
}

output "vpn_tunnel_names" {
  value = module.vpn.tunnel_names
}

# -----------------------------------------------------------------------------
# modules/gcp/db
# -----------------------------------------------------------------------------

output "db_instance_name" {
  value = module.db.instance_name
}

output "db_connection_name" {
  value = module.db.connection_name
}

# GCP 시크릿의 MYSQL_URL 주소, AWS 관리 EC2 에서 VPN 경유 접속에 사용
output "db_private_ip_address" {
  value = module.db.private_ip_address
}

# gitops ExternalSecret remoteRef.key
output "db_app_secret_id" {
  value = module.db.db_app_secret_id
}

output "db_migration_job_id" {
  value = module.db.migration_job_id
}

# -----------------------------------------------------------------------------
# modules/gcp/traffic — ① 파트(Route 53) 전달값 및 LB 상태
# -----------------------------------------------------------------------------

output "traffic_lb_ip_address" {
  description = "Route 53 Secondary 레코드에 등록할 GCP 외부 HTTPS LB IP"
  value       = module.traffic.lb_ip_address
}

output "traffic_cert_dns_auth_records" {
  description = "Route 53 에 등록할 Certificate Manager DNS 인증용 CNAME 레코드"
  value       = module.traffic.cert_dns_auth_records
}

output "traffic_notice_bucket_name" {
  value = module.traffic.notice_bucket_name
}

output "traffic_backend_service_id" {
  value = module.traffic.backend_service_id
}

output "traffic_serving_target" {
  value = module.traffic.serving_target
}

# -----------------------------------------------------------------------------
# modules/gcp/iam · gke (gke_* 출력은 Phase 1 에서 null)
# -----------------------------------------------------------------------------

output "iam_gke_node_sa_email" {
  value = module.iam.gke_node_sa_email
}

output "iam_eso_sa_email" {
  description = "gitops platform/gcp/eso/values.yaml iam.gke.io/gcp-service-account 값"
  value       = module.iam.eso_sa_email
}

output "gke_cluster_name" {
  value = one(module.gke[*].cluster_name)
}

output "gke_cluster_location" {
  value = one(module.gke[*].cluster_location)
}

output "gke_cluster_endpoint" {
  value     = one(module.gke[*].cluster_endpoint)
  sensitive = true
}

output "gke_workload_identity_pool" {
  value = one(module.gke[*].workload_identity_pool)
}

output "gke_system_node_pool_name" {
  value = one(module.gke[*].system_node_pool_name)
}

output "gke_app_node_pool_name" {
  value = one(module.gke[*].app_node_pool_name)
}

output "traffic_armor_policy_id" {
  description = "Cloud Armor 보안 정책 ID"
  value       = module.traffic.armor_policy_id
}

output "traffic_armor_mode" {
  description = "Cloud Armor 동작 모드 (preview / enforce)"
  value       = module.traffic.armor_mode
}

# -----------------------------------------------------------------------------
# monitoring-dashboard.tf — VetCore GCP DR 대시보드 (민감 정보 없음, 프로젝트 ID 는 URL 에 포함되므로 PR·이슈에 붙이지 않음)
# -----------------------------------------------------------------------------

# 대시보드 리소스 ID (projects/<번호>/dashboards/<ID>)
output "monitoring_dashboard_id" {
  description = "VetCore GCP DR Cloud Monitoring 대시보드 ID"
  value       = google_monitoring_dashboard.vetcore_dr.id
}

# 콘솔 바로가기 — ID 마지막 부분(대시보드 ID)과 프로젝트 ID 로 조합
output "monitoring_dashboard_console_url" {
  description = "VetCore GCP DR 대시보드 콘솔 URL"
  value       = "https://console.cloud.google.com/monitoring/dashboards/builder/${element(split("/", google_monitoring_dashboard.vetcore_dr.id), length(split("/", google_monitoring_dashboard.vetcore_dr.id)) - 1)}?project=${var.gcp_project_id}"
}
