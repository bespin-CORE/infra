# =============================================================================
# envs/gcp-prod — GCP Pilot Light DR 본 서비스 루트 (bootstrap/gcp 다음, 두 번째 GCP 루트)
# - 이 PR 범위: 루트 골격만 (naming 모듈 + provider + backend + 2-Phase 변수)
#   → 아직 GCP 리소스를 만들지 않음 (plan 결과 0 to add)
# - 각 파트 모듈(modules/gcp/*)은 담당자가 후속 PR 에서 아래 [모듈 연결 위치] 에 붙임
# =============================================================================

# [네이밍 모듈] 리소스 이름(module.naming.names.*)·라벨의 단일 소스
# - cloud = "gcp", dr_role = "standby" 는 이 루트에서 고정값으로 전달
#   (common_variables.tf 기본값은 AWS 기준 aws/primary 이므로, 1단 공통 tfvars 값과 관계없이
#    GCP 루트의 라벨·이름이 항상 gcp/standby 가 되도록 코드에서 못박음)
# - var.cloud·var.dr_role 을 조건식으로 참조하는 이유: 결과는 항상 "gcp"·"standby" 이지만,
#   common_variables.tf 는 해시 동일 유지 파일이라 tflint-ignore 주석을 달 수 없으므로
#   변수를 참조해 tflint terraform_unused_declarations 경고(→ CI 실패)를 피하기 위함 (bootstrap/gcp 와 동일)
# - default_labels 에 들어가는 것: project·env·cloud·dr_role·team·owner·cost_center·managed_by·part (9개)
#   → part 는 루트 기본값("network")이 들어가고, tier·lifecycle 은 들어가지 않음
#   → 각 child module 은 리소스 labels 에 tier·lifecycle 을 직접 붙여야 함 (module.naming.tier_tags["<tier>"])
# - part 주의: 리소스 labels 에 part 가 없으면 provider default_labels 의 part="network" 가 붙어
#   모듈 비용이 cicd·k8s·data 대신 network 로 집계됨 → 리소스 labels 에 part 도 명시
#   규칙: labels = merge(module.naming.tier_tags["<tier>"], { part = var.part })
#   (리소스 labels 와 provider default_labels 의 키가 겹치면 리소스 labels 값이 우선)
module "naming" {
  source = "../../modules/naming"

  project       = var.project
  cloud         = var.cloud == "gcp" ? var.cloud : "gcp"
  env           = var.env
  dr_role       = var.dr_role == "standby" ? var.dr_role : "standby"
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = var.tier
  lifecycle_tag = var.lifecycle_tag
  part          = var.part
}

# =============================================================================
# [모듈 연결 위치] 후속 PR 에서 아래 순서로 module 블록을 추가
#
#   모듈                    tier   part      담당·비고
#   ----------------------  -----  --------  ------------------------------------------------
#   modules/gcp/registry    cmn    cicd      ✅ 연결됨. wif_pool_name = bootstrap/gcp 출력
#   modules/gcp/vpc         cmn    network   VPC·서브넷·PSA·Cloud NAT·방화벽
#   modules/gcp/vpn         cmn    network   HA VPN ↔ AWS (vpc 출력 사용)
#   modules/gcp/iam         cmn    k8s       ✅ 연결됨. GKE 노드·ESO SA (Phase 2에서 GKE WI 바인딩)
#   modules/gcp/gke         app    k8s       ✅ 연결됨. GKE 클러스터 (Phase 2: enable_cluster_resources = true, vpc·iam 출력 사용)
#   modules/gcp/db          db     data      Cloud SQL·DMS·덤프 버킷·Secret Manager
#   modules/gcp/traffic     web    network   ✅ 연결됨. 외부 LB·공지 버킷·인증서 (Phase 2에서 GKE NEG 연결)
#
# - 호출 형식 예시 (공통 변수 11개는 그대로 넘기고 tier·part 만 모듈 값으로 고정):
#
#   module "registry" {
#     source = "../../modules/gcp/registry"
#
#     project       = var.project
#     env           = var.env
#     cloud         = module.naming.default_labels["cloud"]
#     dr_role       = module.naming.default_labels["dr_role"]
#     team          = var.team
#     owner         = var.owner
#     cost_center   = var.cost_center
#     managed_by    = var.managed_by
#     lifecycle_tag = var.lifecycle_tag
#     tier          = "cmn"
#     part          = "cicd"
#     # ... 모듈 전용 입력
#   }
#
# - 모듈 안 리소스 라벨 예시 (tier·lifecycle + 모듈 part 를 리소스에 직접 부착):
#     labels = merge(module.naming.tier_tags["cmn"], { part = var.part })
#
# - 클러스터가 있어야 하는 리소스(GKE NEG 연결 등)는 var.enable_cluster_resources 로 감쌈
#   (PHASE=1: false, PHASE=2: true — Makefile 이 -var 로 넘김)
# =============================================================================

# 컨테이너 이미지 저장소(Artifact Registry) + bespin-CORE/app CI push SA(WIF) — CI/CD 담당 (part = cicd)
# - cloud·dr_role 은 조건식으로 gcp·standby 고정 (naming 모듈 호출과 같은 tflint-safe 패턴)
# - wif_pool_name 은 bootstrap/gcp 출력값 → 2단 tfvars 로만 전달 (프로젝트 번호 포함, 커밋 금지)
# - 레포지토리는 prevent_destroy = true (modules/gcp/registry/README.md "삭제 보호")
module "registry" {
  source = "../../modules/gcp/registry"

  project       = var.project
  env           = var.env
  cloud         = var.cloud == "gcp" ? var.cloud : "gcp"
  dr_role       = var.dr_role == "standby" ? var.dr_role : "standby"
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = "cmn"
  lifecycle_tag = var.lifecycle_tag
  part          = "cicd"

  gcp_project_id = var.gcp_project_id
  gcp_region     = var.gcp_region
  wif_pool_name  = var.wif_pool_name
  github_org     = var.github_org
  app_repo_name  = var.app_repo_name
}

# 네트워크(VPC·서브넷·PSA·Cloud NAT·방화벽·관리 VM) — 담당 ① (part = network)
module "vpc" {
  source = "../../modules/gcp/vpc"

  project       = var.project
  env           = var.env
  cloud         = module.naming.default_labels["cloud"]
  dr_role       = module.naming.default_labels["dr_role"]
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = "cmn"
  lifecycle_tag = var.lifecycle_tag
  part          = "network"

  gcp_region        = var.gcp_region
  app_subnet_cidr   = var.vpc_app_subnet_cidr
  gke_pods_cidr     = var.vpc_gke_pods_cidr
  gke_services_cidr = var.vpc_gke_services_cidr
  mgmt_subnet_cidr  = var.vpc_mgmt_subnet_cidr
  psa_cidr          = var.vpc_psa_cidr
  enable_nat        = var.vpc_enable_nat

  enable_mgmt_vm         = var.vpc_enable_mgmt_vm
  mgmt_vm_zone           = var.vpc_mgmt_vm_zone
  mgmt_vm_machine_type   = var.vpc_mgmt_vm_machine_type
  mgmt_vm_desired_status = var.vpc_mgmt_vm_desired_status
  mgmt_vm_startup_script = var.vpc_mgmt_install_k8s_tools ? file("${path.module}/../../scripts/setup-mgmt-vm.sh") : null
}

# HA VPN ↔ AWS Site-to-Site VPN (BGP) — 담당 ① (part = network)
# - 2단계: 게이트웨이·Cloud Router 먼저(비용 없음) → AWS 터널 정보(vpn_aws_tunnels)를 받으면 터널·BGP 생성
# - 순서·값 전달은 modules/gcp/vpn/README.md
module "vpn" {
  source = "../../modules/gcp/vpn"

  project       = var.project
  env           = var.env
  cloud         = module.naming.default_labels["cloud"]
  dr_role       = module.naming.default_labels["dr_role"]
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = "cmn"
  lifecycle_tag = var.lifecycle_tag
  part          = "network"

  gcp_region     = var.gcp_region
  network_id     = module.vpc.network_id
  gcp_router_asn = var.vpn_gcp_router_asn
  aws_asn        = var.vpn_aws_asn
  aws_vpc_cidr   = var.vpn_aws_vpc_cidr
  aws_tunnels    = var.vpn_aws_tunnels
  shared_secrets = var.vpn_shared_secrets

  shared_secrets_version = var.vpn_shared_secrets_version

  # 터널 다운 알림 (모든 터널 = Critical, 일부 = Warning). 비우면 정책 미생성
  critical_notification_channels = var.alerts_critical_notification_channels
  warning_notification_channels  = var.alerts_warning_notification_channels

  # PSA(Cloud SQL) 는 피어링 대역이라 ALL_SUBNETS 에 안 들어감 → 직접 광고해야 DMS 응답이 돌아옴
  extra_advertised_ranges = [
    { range = module.vpc.psa_cidr, description = "PSA (Cloud SQL, DMS)" },
  ]
}

# GKE 노드·ESO 서비스 어카운트 + Artifact Registry 읽기·Workload Identity 바인딩 — 담당 ①/② (part = k8s)
# - 노드 SA·ESO SA 는 Phase 1 에도 생성, KSA → GSA WI 바인딩은 Phase 2(GKE 생성 뒤)에만 생성
module "iam" {
  source = "../../modules/gcp/iam"

  project       = var.project
  env           = var.env
  cloud         = module.naming.default_labels["cloud"]
  dr_role       = module.naming.default_labels["dr_role"]
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = "cmn"
  lifecycle_tag = var.lifecycle_tag
  part          = "k8s"

  gcp_project_id = var.gcp_project_id
  artifact_registry_repository = {
    location = var.gcp_region
    name     = module.registry.repository_id
  }

  enable_workload_identity = var.enable_cluster_resources
  workload_identity_pool   = var.enable_cluster_resources ? module.gke[0].workload_identity_pool : null
}

# GKE Standard DR 대기 클러스터 — 담당 ② (part = k8s)
# - Phase 2(enable_cluster_resources = true)에만 생성
# - 첫 Phase 2 apply 는 traffic NEG 조회 순서 때문에 -target=module.gke -target=module.iam 으로 먼저 생성 후 gitops bootstrap
module "gke" {
  count  = var.enable_cluster_resources ? 1 : 0
  source = "../../modules/gcp/gke"

  project       = var.project
  env           = var.env
  cloud         = module.naming.default_labels["cloud"]
  dr_role       = module.naming.default_labels["dr_role"]
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = "app"
  lifecycle_tag = var.lifecycle_tag
  part          = "k8s"

  gcp_project_id             = var.gcp_project_id
  location                   = "${var.gcp_region}-a"
  network_self_link          = module.vpc.network_self_link
  subnet_self_link           = module.vpc.app_subnet_self_link
  pods_range_name            = module.vpc.gke_pods_range_name
  services_range_name        = module.vpc.gke_services_range_name
  mgmt_subnet_cidr           = module.vpc.mgmt_subnet_cidr
  app_subnet_cidr            = module.vpc.app_subnet_cidr
  pods_cidr                  = var.vpc_gke_pods_cidr
  node_service_account_email = module.iam.gke_node_sa_email

  np_system_enabled     = var.gke_np_system_enabled
  np_app_min_node_count = var.gke_np_app_min_node_count
  np_app_max_node_count = var.gke_np_app_max_node_count
  deletion_protection   = var.gke_deletion_protection
}

# DR 대기 DB(Cloud SQL MySQL 8.4)·DMS 연속 복제·Secret Manager 항목 — 담당 ④ (part = data)
# - DMS 는 VPN·RDS 복제 계정이 준비된 뒤 db_enable_dms = true 로 켬 (A7 [5]단계)
module "db" {
  source = "../../modules/gcp/db"

  project       = var.project
  env           = var.env
  cloud         = module.naming.default_labels["cloud"]
  dr_role       = module.naming.default_labels["dr_role"]
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = "db"
  lifecycle_tag = var.lifecycle_tag
  part          = "data"

  region            = var.gcp_region
  network_id        = module.vpc.network_id
  psa_connection_id = module.vpc.psa_connection_id # PSA 연결 → Cloud SQL 생성 순서 보장

  cloudsql_tier               = var.db_cloudsql_tier
  cloudsql_name_suffix        = var.db_cloudsql_name_suffix
  enable_dms                  = var.db_enable_dms
  rds_source_host             = var.db_rds_source_host
  migration_job_desired_state = var.db_dms_desired_state
  backup_enabled              = var.db_backup_enabled
  deletion_protection         = var.db_deletion_protection

  # DMS 복제 지연 알림 (db_enable_dms = true 일 때만). 비우면 정책 미생성
  critical_notification_channels = var.alerts_critical_notification_channels
}

# 외부 HTTPS LB·공지 버킷·Certificate Manager 인증서 (Phase 1=공지, Phase 2=GKE WEB NEG)
module "traffic" {
  source = "../../modules/gcp/traffic"

  project       = var.project
  env           = var.env
  cloud         = module.naming.default_labels["cloud"]
  dr_role       = module.naming.default_labels["dr_role"]
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = "web"
  lifecycle_tag = var.lifecycle_tag
  part          = "network"

  gcp_project_id               = var.gcp_project_id
  domain_name                  = var.traffic_domain_name
  san_prefixes                 = var.traffic_san_prefixes
  enable_notice_cdn            = var.traffic_enable_notice_cdn
  enable_app_backend           = var.enable_cluster_resources
  serve_app                    = var.traffic_serve_app
  web_neg_name                 = var.traffic_web_neg_name
  web_neg_zone                 = var.traffic_web_neg_zone
  cloud_armor_policy_self_link = var.traffic_cloud_armor_policy_self_link
  enable_armor                 = var.traffic_enable_armor
  armor_mode                   = var.traffic_armor_mode
  # 요청 수 제한: WAF 규칙과 따로 preview·enforce. 한도는 부하 테스트로 확정 (기본값은 k6 가 넘는 임시 값)
  armor_rate_limit_mode               = var.traffic_armor_rate_limit_mode
  armor_rate_limit_interval_sec       = var.traffic_armor_rate_limit_interval_sec
  armor_rate_limit_per_ip             = var.traffic_armor_rate_limit_per_ip
  armor_per_ip_limit_enabled          = var.traffic_armor_per_ip_limit_enabled
  armor_rate_limit_total              = var.traffic_armor_rate_limit_total
  armor_login_rate_limit              = var.traffic_armor_login_rate_limit
  armor_login_rate_limit_interval_sec = var.traffic_armor_login_rate_limit_interval_sec
  armor_exempt_cidrs                  = var.traffic_armor_exempt_cidrs # k6 출발지 예외 (값은 커밋 금지)

  # dr.<domain> 앱 Uptime Check (Pilot Light 대기 중에는 503 이라 기본 false) + 실패 알림
  enable_uptime_check         = var.traffic_enable_uptime_check
  alert_notification_channels = var.alerts_critical_notification_channels
}
