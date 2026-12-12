# =============================================================================
# envs/gcp-prod — 이 루트 전용 입력 변수
# - 공통 라벨 변수 11개는 common_variables.tf (해시 동일 유지 파일) 에 있음
# - 실제 값은 state 버킷의 2단 tfvars(tfvars/gcp-prod/terraform.tfvars)에만 둠
# =============================================================================

# 대상 GCP 프로젝트 ID (필수, 기본값 없음) — public 레포라 코드·PR 에 실제 값을 적지 않음
variable "gcp_project_id" {
  description = "대상 GCP 프로젝트 ID"
  type        = string
}

# 리소스 배포 리전 (서울). bootstrap/gcp 와 같은 값을 써야 state 버킷·리소스 리전이 일치
variable "gcp_region" {
  description = "GCP 리전"
  type        = string
  default     = "asia-northeast3"
}

# [2-Phase] 클러스터(GKE) 의존 리소스 생성 여부
# - PHASE=1 (false): 클러스터 전 기반 리소스만 / PHASE=2 (true): GKE 생성·NEG 연결 단계
# - Makefile `make plan-gcp PHASE=1|2` 가 -var=enable_cluster_resources=... 로 넘기므로
#   변수가 없으면 plan 이 "undeclared variable" 로 실패함 → 모듈이 없어도 미리 선언
# - 기본값 false: 변수 파일에 값이 없을 때 클러스터 의존 리소스를 만들지 않는 안전한 쪽
variable "enable_cluster_resources" {
  description = "GKE 클러스터 의존 리소스 생성 여부 (PHASE=1: false, PHASE=2: true)"
  type        = bool
  default     = false
}

# -----------------------------------------------------------------------------
# modules/gcp/registry — Artifact Registry·ci-push SA (설명: modules/gcp/registry/README.md)
# -----------------------------------------------------------------------------

# bootstrap/gcp 출력 wif_pool_name (projects/<GCP_PROJECT_NUMBER>/locations/global/workloadIdentityPools/<pool_id>)
# - 필수·기본값 없음: 프로젝트 번호가 들어가므로 2단 tfvars 로만 전달
variable "wif_pool_name" {
  description = "GitHub Actions Workload Identity Pool 전체 리소스 이름 (bootstrap/gcp 출력 wif_pool_name)"
  type        = string
}

# ci-push SA 가장을 허용할 GitHub 조직 (bootstrap/gcp github_org 와 같은 값)
variable "github_org" {
  description = "ci-push SA 가장을 허용할 GitHub 조직 이름"
  type        = string
  default     = "bespin-CORE"
}

# 이미지를 push 하는 앱 레포 이름 (<github_org>/<app_repo_name> 만 가장 가능)
variable "app_repo_name" {
  description = "ci-push SA 가장을 허용할 앱 레포 이름"
  type        = string
  default     = "app"
}

# -----------------------------------------------------------------------------
# modules/gcp/vpc (vpc_ 접두사) — 대역 계획: modules/gcp/vpc/README.md "CIDR"
# -----------------------------------------------------------------------------

variable "vpc_app_subnet_cidr" {
  description = "앱 서브넷(GKE 노드) 대역"
  type        = string
  default     = "10.20.0.0/22"
}

variable "vpc_gke_pods_cidr" {
  description = "GKE 파드 보조 대역 (/20 = 노드 최대 16대, 최대 파드 110 기본)"
  type        = string
  default     = "10.21.0.0/20"
}

variable "vpc_gke_services_cidr" {
  description = "GKE 서비스 보조 대역. null 이면 GKE 관리형 기본 대역 사용"
  type        = string
  default     = "10.22.0.0/20"
}

variable "vpc_mgmt_subnet_cidr" {
  description = "관리 서브넷(관리 VM) 대역"
  type        = string
  default     = "10.20.4.0/24"
}

# 바꾸면 AWS 쪽(envs/aws-prod tfvars 의 GCP PSA 대역)도 같이 바꿔야 함 → AWS 담당에게 알림
variable "vpc_psa_cidr" {
  description = "Private Services Access 예약 대역 (Cloud SQL·DMS). AWS RDS SG·VPN 라우팅과 같은 값"
  type        = string
  default     = "10.30.0.0/20"
}

variable "vpc_enable_nat" {
  description = "Cloud NAT 생성 여부. false 면 NAT 만 지움 (라우터 유지)"
  type        = bool
  default     = true
}

variable "vpc_enable_mgmt_vm" {
  description = "관리 VM 생성 여부"
  type        = bool
  default     = true
}

variable "vpc_mgmt_vm_machine_type" {
  description = "관리 VM 머신 타입"
  type        = string
  default     = "e2-small"
}

variable "vpc_mgmt_vm_desired_status" {
  description = "관리 VM 전원 상태. null 이면 Terraform 이 관리하지 않음 (평소 사람이 중지·시작)"
  type        = string
  default     = null
}

variable "vpc_mgmt_vm_zone" {
  description = "관리 VM 존. null = gcp_region 의 \"-a\" 존. 지정 시 gcp_region 안의 존이어야 함"
  type        = string
  default     = null
}

variable "vpc_mgmt_install_k8s_tools" {
  description = "관리 VM 최초 부팅 때 scripts/setup-mgmt-vm.sh 실행 (gcloud·gke-gcloud-auth-plugin·kubectl·helm·k9s·kustomize·kubeconform·argocd·mysql-client)"
  type        = bool
  default     = true
}

# -----------------------------------------------------------------------------
# modules/gcp/vpn — AWS Site-to-Site VPN 연결 (값 전달 순서는 modules/gcp/vpn/README.md)
# -----------------------------------------------------------------------------

variable "vpn_gcp_router_asn" {
  description = "Cloud Router BGP ASN. envs/aws-prod vpn_gcp_router_asn 과 같은 값"
  type        = number
  default     = 65010
}

variable "vpn_aws_asn" {
  description = "AWS VGW ASN. envs/aws-prod vpn_amazon_side_asn 과 같은 값"
  type        = number
  default     = 64512
}

variable "vpn_aws_vpc_cidr" {
  description = "AWS VPC 대역 (ICMP 허용 출발지)"
  type        = string
  default     = "10.10.0.0/20"
}

variable "vpn_aws_tunnels" {
  description = "envs/aws-prod 출력 vpn_tunnels_for_gcp (버킷 tfvars). 비우면 게이트웨이·라우터만 생성"
  type = list(object({
    outside_ip    = string
    vgw_inside_ip = string
    cgw_inside_ip = string
  }))
  default = []
}

variable "vpn_shared_secrets" {
  description = "터널별 PSK (vpn_aws_tunnels 순서). 버킷 tfvars 로만 전달 (커밋 금지). envs/aws-prod vpn_preshared_keys 와 같은 값"
  type        = list(string)
  default     = []
  sensitive   = true
}

variable "vpn_shared_secrets_version" {
  description = "PSK 를 바꿀 때 1씩 올림 (GCP 는 PSK 를 state 에 저장하지 않는 write-only 라 변경 감지용)"
  type        = number
  default     = 1
}

# -----------------------------------------------------------------------------
# modules/gcp/db (db_ 접두사) — 절차: modules/gcp/db/README.md "구축 순서"
# -----------------------------------------------------------------------------

# 사양 변경은 재시작 → 성능 테스트로 확정해 DMS 시작 전에 반영
variable "db_cloudsql_tier" {
  description = "Cloud SQL 머신 타입"
  type        = string
  default     = "db-custom-1-3840"
}

# DMS 재구성 때만 바꿈 (승격된 인스턴스는 state rm 으로 분리·보관 → 새 이름으로 생성). 모듈 README "DMS 재구성"
variable "db_cloudsql_name_suffix" {
  description = "Cloud SQL 인스턴스 이름 접미사 (예: -r2). 빈 값이면 기본 이름"
  type        = string
  default     = ""
}

variable "db_enable_dms" {
  description = "DMS 연결 프로필·이전 작업 생성. VPN 터널·RDS SG(PSA 대역)·복제 계정 준비 후 true"
  type        = bool
  default     = false
}

# AWS state 를 읽지 않고 tfvars 로만 받음 (AWS 장애 중에도 GCP apply 가 막히지 않게)
variable "db_rds_source_host" {
  description = "RDS 엔드포인트 (VPN 경유로 닿는 사설 주소). db_enable_dms = true 일 때 필요"
  type        = string
  default     = ""
}

variable "db_dms_desired_state" {
  description = "DMS 이전 작업 상태 (NOT_STARTED → 검증 후 RUNNING)"
  type        = string
  default     = "NOT_STARTED"
}

# 복제본(DMS 대상) 동안 false. DMS 승격 직후 db_enable_dms = false 와 함께 true 로 바꿔 apply (모듈 README "승격 후")
variable "db_backup_enabled" {
  description = "Cloud SQL 자동 백업 + PITR"
  type        = bool
  default     = false
}

# 팀 규칙상 true. Cloud SQL 을 지울 때만 false 로 apply 한 뒤 destroy
variable "db_deletion_protection" {
  description = "Cloud SQL 삭제 보호 (Terraform + GCP API 양쪽)"
  type        = bool
  default     = true
}

# -----------------------------------------------------------------------------
# modules/gcp/traffic — 외부 HTTPS LB·공지 버킷·Certificate Manager
# -----------------------------------------------------------------------------

variable "traffic_domain_name" {
  description = "GCP LB Certificate Manager 대표 도메인"
  type        = string
  default     = "bespin-core.cloud"
}

variable "traffic_san_prefixes" {
  description = "GCP 인증서 추가 SAN 접두사 목록 (dr = DR 전환 전 스모크 테스트용 dr.<도메인>, url_map host_rule 과 짝)"
  type        = list(string)
  default     = ["dr", "www"]
}

variable "traffic_enable_notice_cdn" {
  description = "공지 페이지 Backend Bucket Cloud CDN 활성화 여부"
  type        = bool
  default     = true
}

variable "traffic_serve_app" {
  description = "true 면 HTTPS LB 기본 경로를 공지 버킷 → GKE WEB NEG 로 전환 (enable_cluster_resources = true 필요)"
  type        = bool
  default     = false
}

variable "traffic_web_neg_name" {
  description = "GKE vetcore-web Service 가 만드는 독립형 NEG 이름"
  type        = string
  default     = "vetcore-gcp-prod-pri-app-neg-web"
}

variable "traffic_web_neg_zone" {
  description = "GKE 클러스터·NEG 존"
  type        = string
  default     = "asia-northeast3-a"
}

variable "traffic_cloud_armor_policy_self_link" {
  description = "WEB 백엔드 서비스에 연결할 Cloud Armor 정책 self_link (선택 사항)"
  type        = string
  default     = null
}

variable "traffic_enable_armor" {
  description = "Cloud Armor 보안 정책 생성·WEB 백엔드 서비스 연결 여부 (traffic_cloud_armor_policy_self_link 와 같이 쓸 수 없음)"
  type        = bool
  default     = true
}

variable "traffic_armor_mode" {
  description = "Cloud Armor 동작 모드. preview = 로그만 (AWS waf_mode = count), enforce = 403 차단"
  type        = string
  default     = "preview"
}

variable "traffic_armor_rate_limit_mode" {
  description = "Cloud Armor 요청 수 제한 동작. preview: 로그만, enforce: 429 대기 페이지로 차단 (WAF 규칙 traffic_armor_mode 와 따로)"
  type        = string
  default     = "preview"
}

variable "traffic_armor_rate_limit_interval_sec" {
  description = "Cloud Armor 요청 수를 세는 구간(초)"
  type        = number
  default     = 60
}

variable "traffic_armor_rate_limit_per_ip" {
  description = "Cloud Armor IP 하나당 구간 요청 수 한도. 기본 300 (modules/gcp/traffic/variables.tf 설명 참고)"
  type        = number
  default     = 300
}

variable "traffic_armor_login_rate_limit" {
  description = "Cloud Armor POST /login 을 IP 하나가 구간 안에 보낼 수 있는 횟수. 기본 20 (modules/gcp/traffic/variables.tf 설명 참고)"
  type        = number
  default     = 20
}

variable "traffic_armor_login_rate_limit_interval_sec" {
  description = "Cloud Armor 로그인 시도 수를 세는 구간(초). 기본 300"
  type        = number
  default     = 300
}

variable "traffic_armor_per_ip_limit_enabled" {
  description = "Cloud Armor 요청 수 제한 선택. false(기본): 전체 제한, true: 전체 대신 IP 별 제한. 로그인 전용 제한은 유지 (modules/gcp/traffic/variables.tf 설명 참고)"
  type        = bool
  default     = false
}

variable "traffic_armor_exempt_cidrs" {
  description = "Cloud Armor 예외(모든 규칙 건너뜀) 출발지 IPv4 CIDR = 부하 테스트 k6 출발지. 공개 레포라 커밋하지 않고 -var·tfvars 로만 넘김"
  type        = list(string)
  default     = []
  sensitive   = true
}

variable "traffic_armor_rate_limit_total" {
  description = "Cloud Armor 전체(모든 요청 합계) 구간 요청 수 한도. 기본 30000(60초) = 500 RPS, GCP k6 실측(12/11) 기준 (modules/gcp/traffic/variables.tf 설명 참고)"
  type        = number
  default     = 30000
}

variable "traffic_enable_uptime_check" {
  description = "dr.<domain> 앱 Uptime Check 생성 (Phase 2 + WEB 파드 기동 후 true). Pilot Light 대기 중에는 503 이라 false"
  type        = bool
  default     = false
}

# -----------------------------------------------------------------------------
# modules/gcp/gke (gke_ 접두사) — 설명: modules/gcp/gke/README.md
# -----------------------------------------------------------------------------

variable "gke_np_system_enabled" {
  description = "false 면 np-system 노드 0대 (EKS eks_ng_system_enabled 대응). Cloud NAT 를 끄기 전에 먼저 내림"
  type        = bool
  default     = true
}

variable "gke_np_app_min_node_count" {
  description = "np-app 최소 노드 수 (Cluster Autoscaler). Pilot Light 평소 0대 유지"
  type        = number
  default     = 0
}

variable "gke_np_app_max_node_count" {
  description = "np-app 최대 노드 수 (Cluster Autoscaler). e2-standard-4 기준 3대 = WAS 최대 12개 수용, 지역 CPU 14 vCPU 이내. 파드 대역 /20 기준 최대 15"
  type        = number
  default     = 3
}

variable "gke_deletion_protection" {
  description = "GKE 클러스터 삭제 보호 (내릴 때는 먼저 false 로 apply)"
  type        = bool
  default     = true
}

# -----------------------------------------------------------------------------
# Cloud Monitoring 알림 채널 (alerts_ 접두사) — vpn·db·traffic 모듈 알림 정책에 공통 전달
# - 채널은 콘솔·gcloud 로 사람이 먼저 만들고(Slack·이메일 등) ID 만 버킷 2단 tfvars 에 넣음
# - 기본값 [] = 알림 정책을 하나도 만들지 않음 (CI 읽기 전용 plan 이 기존 tfvars 로 그대로 통과)
# - 형식: projects/<프로젝트 ID>/notificationChannels/<번호>
# -----------------------------------------------------------------------------

variable "alerts_critical_notification_channels" {
  description = "Critical 알림 채널 ID 목록 (VPN 전체 다운·DMS 복제 지연·DR 앱 Uptime 실패)"
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for c in var.alerts_critical_notification_channels : can(regex("^projects/[^/]+/notificationChannels/[0-9]+$", c))])
    error_message = "alerts_critical_notification_channels 는 projects/<project>/notificationChannels/<번호> 형식이어야 합니다."
  }
}

variable "alerts_warning_notification_channels" {
  description = "Warning 알림 채널 ID 목록 (VPN 일부 터널 다운 = 이중화 저하)"
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for c in var.alerts_warning_notification_channels : can(regex("^projects/[^/]+/notificationChannels/[0-9]+$", c))])
    error_message = "alerts_warning_notification_channels 는 projects/<project>/notificationChannels/<번호> 형식이어야 합니다."
  }
}
