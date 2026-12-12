# AWS 주 사이트 루트. 모듈 구성·추가 순서는 README.md

module "naming" {
  source = "../../modules/naming"

  project       = var.project
  env           = var.env
  cloud         = var.cloud
  dr_role       = var.dr_role
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = var.tier
  lifecycle_tag = var.lifecycle_tag
  part          = var.part
}

module "vpc" {
  source = "../../modules/aws/vpc"

  project       = var.project
  env           = var.env
  cloud         = var.cloud
  dr_role       = var.dr_role
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = "cmn"
  lifecycle_tag = var.lifecycle_tag
  part          = "network"

  enable_nat = var.vpc_enable_nat

  enable_mgmt_ec2                = var.vpc_enable_mgmt_ec2
  mgmt_instance_type             = var.vpc_mgmt_instance_type
  mgmt_root_volume_size_gb       = var.vpc_mgmt_root_volume_size_gb
  mgmt_extra_managed_policy_arns = var.vpc_mgmt_extra_managed_policy_arns
  mgmt_user_data                 = var.vpc_mgmt_install_k8s_tools ? file("${path.module}/../../scripts/setup-mgmt-ec2.sh") : null

  # 장애 주입: RDS 주소를 NXDOMAIN 으로 막는 DNS Firewall. 켜고 끄는 건 vpc_dns_fault_injection_enabled
  dns_fault_block_domains     = [module.db.address]
  dns_fault_injection_enabled = var.vpc_dns_fault_injection_enabled
}

# Site-to-Site VPN ↔ GCP HA VPN (BGP) — 담당 ① (part = network)
# - 2단계: VGW 먼저(비용 없음) → GCP HA VPN IP 를 받아 vpn_gcp_interface_ips 를 채우면 연결 생성
# - 순서·값 전달은 modules/aws/vpn/README.md
module "vpn" {
  source = "../../modules/aws/vpn"

  project       = var.project
  env           = var.env
  cloud         = var.cloud
  dr_role       = var.dr_role
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = "cmn"
  lifecycle_tag = var.lifecycle_tag
  part          = "network"

  vpc_id = module.vpc.vpc_id

  # BGP 경로 전파 (aws_route_table 의 propagating_vgws 와 같이 쓰지 않음 — 서로 지움)
  #   db          : RDS → Cloud SQL(GCP PSA) 응답 경로 (DMS 연속 복제)
  #   app_2a·2c   : 관리 EC2(app 서브넷) → GCP 확인용 ping·mysql, 앱 파드 → GCP
  propagation_route_table_ids = {
    db     = module.vpc.db_route_table_id
    app_2a = module.vpc.private_route_table_ids[0]
    app_2c = module.vpc.private_route_table_ids[1]
  }

  amazon_side_asn   = var.vpn_amazon_side_asn
  gcp_router_asn    = var.vpn_gcp_router_asn
  connection_count  = var.vpn_connection_count
  gcp_interface_ips = var.vpn_gcp_interface_ips
  inside_cidrs      = var.vpn_inside_cidrs
  preshared_keys    = var.vpn_preshared_keys
}

# EKS 클러스터·노드 역할, Karpenter 노드 역할 (Phase 1 에서도 생성: 클러스터 없이 IAM 만)
module "iam" {
  source = "../../modules/aws/iam"

  project       = var.project
  env           = var.env
  cloud         = var.cloud
  dr_role       = var.dr_role
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = "app"
  lifecycle_tag = var.lifecycle_tag
  part          = "k8s"

}

# EKS 클러스터 + ng-system MNG + 관리형 애드온 6개 + Access Entry + Karpenter 중단 처리 SQS·EventBridge
# (Phase 2: enable_cluster_resources = true)
module "eks" {
  source = "../../modules/aws/eks"
  count  = var.enable_cluster_resources ? 1 : 0

  project       = var.project
  env           = var.env
  cloud         = var.cloud
  dr_role       = var.dr_role
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = "app"
  lifecycle_tag = var.lifecycle_tag
  part          = "k8s"

  cluster_role_arn        = module.iam.eks_cluster_role_arn
  node_role_arn           = module.iam.eks_node_role_arn
  karpenter_node_role_arn = module.iam.karpenter_node_role_arn

  subnet_ids        = module.vpc.private_app_subnet_ids # NAT 경로 연결 후 전달됨
  mgmt_sg_id        = module.vpc.mgmt_sg_id
  mgmt_iam_role_arn = module.vpc.mgmt_iam_role_arn

  cluster_version                = var.eks_cluster_version
  endpoint_public_access         = var.eks_endpoint_public_access
  public_access_cidrs            = var.eks_public_access_cidrs
  application_log_retention_days = var.eks_application_log_retention_days
  deletion_protection            = var.eks_deletion_protection
  addon_versions                 = var.eks_addon_versions
  admin_principal_arns           = var.eks_admin_principal_arns
  viewer_principal_arns          = var.eks_viewer_principal_arns

  ng_system_release_version = var.eks_ng_system_release_version
  ng_system_instance_types  = var.eks_ng_system_instance_types
  ng_system_disk_size       = var.eks_ng_system_disk_size
  # eks_ng_system_enabled=false 면 노드 0대 (내리는 순서·가드는 guards.tf)
  # 다시 켤 때는 앱 서브넷 ID가 NAT 경로 생성 후 넘어오므로 NAT → 노드 순서로 올라옴
  ng_system_min_size     = var.eks_ng_system_enabled ? var.eks_ng_system_min_size : 0
  ng_system_max_size     = var.eks_ng_system_max_size
  ng_system_desired_size = var.eks_ng_system_enabled ? var.eks_ng_system_desired_size : 0
  ng_system_taint        = var.eks_ng_system_taint
}

# Pod Identity 6종 (lbc, karpenter, eso, db_backup, monitoring, fluent_bit). Phase 2
module "pod_identity" {
  source = "../../modules/aws/pod-identity"
  count  = var.enable_cluster_resources ? 1 : 0

  project       = var.project
  env           = var.env
  cloud         = var.cloud
  dr_role       = var.dr_role
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = "app"
  lifecycle_tag = var.lifecycle_tag
  part          = "k8s"

  cluster_name                     = module.eks[0].cluster_name
  cluster_arn                      = module.eks[0].cluster_arn
  karpenter_node_role_arn          = module.iam.karpenter_node_role_arn
  karpenter_interruption_queue_arn = module.eks[0].karpenter_interruption_queue_arn
  application_log_group_arn        = module.eks[0].application_log_group_arn

  karpenter_namespace        = var.eks_karpenter_namespace
  karpenter_service_account  = var.eks_karpenter_service_account
  lbc_namespace              = var.eks_lbc_namespace
  lbc_service_account        = var.eks_lbc_service_account
  eso_namespace              = var.eks_eso_namespace
  eso_service_account        = var.eks_eso_service_account
  db_backup_namespace        = var.eks_db_backup_namespace
  db_backup_service_account  = var.eks_db_backup_service_account
  monitoring_namespace       = var.eks_monitoring_namespace
  monitoring_service_account = var.eks_monitoring_service_account
  fluent_bit_namespace       = var.eks_fluent_bit_namespace
  fluent_bit_service_account = var.eks_fluent_bit_service_account
  eso_secret_prefixes        = var.eks_eso_secret_prefixes
}

# 서울 통합 로그 버킷(CloudTrail·ALB·VPC Flow·CloudFront) + CloudTrail 트레일, us-east-1 WAF 로그 버킷, us-east-1 공지 페이지 버킷
module "traffic" {
  source = "../../modules/aws/traffic"

  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  project       = var.project
  env           = var.env
  cloud         = var.cloud
  dr_role       = var.dr_role
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = "cmn"
  lifecycle_tag = var.lifecycle_tag
  part          = "network"

  bucket_suffix                    = var.traffic_bucket_suffix
  log_retention_days               = var.traffic_log_retention_days
  waf_log_retention_days           = var.traffic_waf_log_retention_days
  notice_noncurrent_retention_days = var.traffic_notice_noncurrent_retention_days
  abort_incomplete_multipart_days  = var.traffic_abort_incomplete_multipart_days
  enable_waf_bucket                = var.traffic_enable_waf_bucket
  enable_notice_bucket             = var.traffic_enable_notice_bucket

  # Route 53 헬스체크·DR failover 레코드 (Q39). CloudFront·영역 값은 edge 출력에서 받음
  domain_name                = var.edge_domain_name
  zone_id                    = module.edge.zone_id
  cloudfront_domain_name     = module.edge.cloudfront_domain_name
  cloudfront_hosted_zone_id  = module.edge.cloudfront_hosted_zone_id
  create_alarm_health_check  = var.traffic_create_alarm_health_check
  alarm_health_check_enabled = var.traffic_alarm_health_check_enabled
  enable_failover_dns        = var.traffic_enable_failover_dns
  gcp_lb_ip                  = var.traffic_gcp_lb_ip
  gcp_cert_dns_auth_records  = var.traffic_gcp_cert_dns_auth_records
  dr_failover_active         = var.traffic_dr_failover_active
  dr_failover_confirm        = var.traffic_dr_failover_confirm

  # 알람용 헬스체크 HealthCheckStatus 알람 (us-east-1). null 이면 알람은 만들되 알림은 보내지 않음
  alarm_sns_topic_arn = var.alerts_us_east_1_critical_sns_topic_arn
}

# 로드맵 4단계 — RDS MySQL 8.4 (담당 ④)
module "db" {
  source = "../../modules/aws/db"

  project       = var.project
  env           = var.env
  cloud         = var.cloud
  dr_role       = var.dr_role
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = "db"
  lifecycle_tag = var.lifecycle_tag
  part          = "data"

  vpc_id        = module.vpc.vpc_id
  db_subnet_ids = module.vpc.private_db_subnet_ids

  # 3306 허용 출발지. 키는 규칙 이름이라 한 번 정하면 바꾸지 않음
  #   mgmt: 관리 EC2 (스키마 적용·계정 생성·binlog 설정)
  #   eks : EKS 클러스터 SG (앱 파드). Phase 2(enable_cluster_resources = true)에서만 추가
  allowed_security_group_ids = merge(
    { mgmt = module.vpc.mgmt_sg_id },
    var.enable_cluster_resources ? { eks = module.eks[0].cluster_security_group_id } : {},
  )

  # gcp_dms: GCP PSA 대역(Cloud SQL·DMS)에서 VPN 경유 3306. null 이면 규칙 없음
  allowed_cidr_blocks = var.vpn_gcp_psa_cidr == null ? {} : { gcp_dms = var.vpn_gcp_psa_cidr }

  # RDS 알람 4종 → 서울 Warning SNS (null 이면 알람만 만들고 알림은 보내지 않음, 기존 동작과 같음)
  alarm_sns_topic_arn = var.alerts_warning_sns_topic_arn
}

# 로드맵 4단계 — ElastiCache for Valkey, 세션·캐시 (담당 ④)
module "cache" {
  source = "../../modules/aws/cache"

  project       = var.project
  env           = var.env
  cloud         = var.cloud
  dr_role       = var.dr_role
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = "app"
  lifecycle_tag = var.lifecycle_tag
  part          = "data"

  vpc_id           = module.vpc.vpc_id
  cache_subnet_ids = module.vpc.private_db_subnet_ids # RDS와 같은 db 서브넷 2a·2c

  # 6379 허용 출발지: EKS 클러스터 SG 만 (노드·파드). 관리 EC2 는 허용하지 않음
  # eks 는 Phase 2(enable_cluster_resources = true)에서만 생기므로 그때만 규칙을 만듦
  allowed_security_group_ids = var.enable_cluster_resources ? {
    eks = module.eks[0].cluster_security_group_id
  } : {}

  # vetcore/prod/redis 는 apply 때마다 Terraform 이 새 토큰으로 다시 씀 → 잃을 값이 없음
  # destroy 때 바로 지워 다음 apply 에서 같은 이름으로 다시 만들 수 있게 함
  secret_recovery_window_days = 0

  # Valkey 알람 4종 → 서울 Warning SNS (null 이면 알람만 만들고 알림은 보내지 않음)
  alarm_sns_topic_arn = var.alerts_warning_sns_topic_arn
}

# 외부 진입: ACM 2개(서울·us-east-1)·ALB 보안 그룹·CloudFront(VPC origin → LBC 내부 ALB)·Route 53 Alias
# CloudFront 는 2단계: edge_create_cloudfront=false 로 apply → gitops Ingress 로 ALB 생성 → true 로 apply
module "edge" {
  source = "../../modules/aws/edge"

  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  project       = var.project
  env           = var.env
  cloud         = var.cloud
  dr_role       = var.dr_role
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = "web"
  lifecycle_tag = var.lifecycle_tag
  part          = "network"

  domain_name       = var.edge_domain_name
  vpc_id            = module.vpc.vpc_id
  vpc_cidr          = module.vpc.vpc_cidr
  create_cloudfront = var.edge_create_cloudfront

  # apex·www 를 traffic 의 failover 레코드가 맡으면 edge 의 단순 Alias 는 끔 (같은 이름·타입 공존 불가)
  create_apex_www_alias = !var.traffic_enable_failover_dns

  # 503 공지 페이지는 traffic 모듈의 notice 버킷 재사용 (OAC·버킷 정책·파일은 edge 가 연결)
  notice_bucket_name = module.traffic.notice_bucket_name
  notice_bucket_arn  = module.traffic.notice_bucket_arn

  # 운영 도구 내부 진입 (B안): PHZ ops.<도메인>, ACM *.ops, 운영 ALB SG(443 ← 관리 EC2)
  # 운영 ALB 는 gitops 운영 Ingress → LBC 가 생성, 생성 후 edge_create_ops_dns=true 로 *.ops 레코드 연결
  ops_allowed_security_group_ids = { mgmt = module.vpc.mgmt_sg_id }
  ops_allowed_cidrs              = var.edge_ops_allowed_cidrs
  create_ops_dns                 = var.edge_create_ops_dns

  # CloudFront WAF (us-east-1). 처음엔 count 모드로 로그만 쌓고, 오탐 확인 후 block 전환
  enable_waf = var.edge_enable_waf
  waf_mode   = var.edge_waf_mode
  # 요청 수 제한: 관리형 규칙과 따로 count·block 전환. 한도는 부하 테스트로 확정 (기본값은 k6 가 넘는 임시 값)
  waf_rate_limit_mode             = var.edge_waf_rate_limit_mode
  waf_rate_limit_window_sec       = var.edge_waf_rate_limit_window_sec
  waf_rate_limit_per_ip           = var.edge_waf_rate_limit_per_ip
  waf_rate_limit_total            = var.edge_waf_rate_limit_total
  waf_login_rate_limit            = var.edge_waf_login_rate_limit
  waf_login_rate_limit_window_sec = var.edge_waf_login_rate_limit_window_sec
  waf_exempt_cidrs                = var.edge_waf_exempt_cidrs # k6 출발지 예외 (값은 커밋 금지)
  # 로그 on/off 는 plan 때 정해지는 traffic 버킷 스위치로 결정 (버킷 ARN 은 대상 값으로만 사용)
  waf_logging_enabled = var.traffic_enable_waf_bucket
  waf_log_bucket_arn  = module.traffic.waf_logs_bucket_arn
}

# 컨테이너 이미지 레지스트리: ECR 2개(vetcore/web·vetcore/was) + 앱 레포 main 브랜치용 keyless(OIDC) push 역할
# - Phase 1 에서도 항상 생성: 클러스터가 없어도 CI 가 이미지를 먼저 올려 둘 수 있게 하기 위함
# - OIDC 공급자는 bootstrap/aws 가 만든 것을 모듈 안 data 소스로 조회 (remote_state 미사용)
module "registry" {
  source = "../../modules/aws/registry"

  project       = var.project
  env           = var.env
  cloud         = var.cloud
  dr_role       = var.dr_role
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = "cmn"
  lifecycle_tag = var.lifecycle_tag
  part          = "cicd"

  github_oidc_provider_arn = var.registry_github_oidc_provider_arn
  github_org               = var.registry_github_org
  app_repo_name            = var.registry_app_repo_name
  allowed_branch           = var.registry_allowed_branch
  keep_tagged_images       = var.registry_keep_tagged_images
  untagged_expire_days     = var.registry_untagged_expire_days
}
