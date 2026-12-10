# =============================================================================
# modules/gcp/gke/variables.tf — 모듈 전용 입력 (공통 11개는 common_variables.tf)
# 구조는 modules/aws/eks 와 맞춤: 클러스터 → 시스템 노드(np-system) → 앱 노드(np-app = Karpenter 대응)
# =============================================================================

# -----------------------------------------------------------------------------
# 다른 모듈에서 받는 값 (module.vpc·module.iam)
# -----------------------------------------------------------------------------

variable "gcp_project_id" {
  description = "GCP 프로젝트 ID (Workload Identity 풀 <project>.svc.id.goog). 루트 var.gcp_project_id"
  type        = string
}

variable "network_self_link" {
  description = "VPC self_link (module.vpc.network_self_link)"
  type        = string
}

variable "subnet_self_link" {
  description = "앱 서브넷 self_link (module.vpc.app_subnet_self_link)"
  type        = string
}

variable "pods_range_name" {
  description = "파드 보조 대역 이름 (module.vpc.gke_pods_range_name)"
  type        = string
}

variable "services_range_name" {
  description = "서비스 보조 대역 이름 (module.vpc.gke_services_range_name). null 이면 GKE 관리형 기본 대역"
  type        = string
  default     = null
}

variable "mgmt_subnet_cidr" {
  description = "컨트롤 플레인 접근을 허용할 관리 VM 대역 (module.vpc.mgmt_subnet_cidr). EKS 의 관리 EC2 SG → API 443 대응"
  type        = string

  validation {
    condition     = can(cidrhost(var.mgmt_subnet_cidr, 0))
    error_message = "mgmt_subnet_cidr 는 CIDR 형식이어야 합니다."
  }
}

variable "app_subnet_cidr" {
  description = "GKE 노드 서브넷 대역 (module.vpc.app_subnet_cidr). private_endpoint_enforcement_enabled = true 일 때 노드 → API 통신 허용용"
  type        = string
  default     = null

  validation {
    condition     = var.app_subnet_cidr == null || can(cidrhost(var.app_subnet_cidr, 0))
    error_message = "app_subnet_cidr 는 null 이거나 CIDR 형식이어야 합니다."
  }
}

variable "pods_cidr" {
  description = "GKE 파드 보조 대역 (루트 var.vpc_gke_pods_cidr). private_endpoint_enforcement_enabled = true 일 때 파드 → API 통신 허용용"
  type        = string
  default     = null

  validation {
    condition     = var.pods_cidr == null || can(cidrhost(var.pods_cidr, 0))
    error_message = "pods_cidr 는 null 이거나 CIDR 형식이어야 합니다."
  }
}

variable "node_service_account_email" {
  description = "노드 GSA 이메일 (module.iam, 이름 names.gcp_sa_gke_node). 로그·지표 쓰기와 Artifact Registry 읽기만 가진 최소 권한 SA"
  type        = string
}

# -----------------------------------------------------------------------------
# 클러스터
# -----------------------------------------------------------------------------

variable "location" {
  description = "클러스터 위치. 존(zonal) 1개로 둬 Pilot Light 비용·구성을 최소화 (리전형이면 노드가 존마다 생김)"
  type        = string
  default     = "asia-northeast3-a"
}

variable "release_channel" {
  description = "GKE 릴리스 채널 (REGULAR·STABLE). 버전은 채널이 관리하고 Terraform 에 고정하지 않음"
  type        = string
  default     = "REGULAR"

  validation {
    condition     = contains(["RAPID", "REGULAR", "STABLE"], var.release_channel)
    error_message = "release_channel 은 RAPID·REGULAR·STABLE 중 하나여야 합니다."
  }
}

variable "deletion_protection" {
  description = "클러스터 삭제 보호 (EKS deletion_protection 대응). 내릴 때는 먼저 false 로 apply"
  type        = bool
  default     = true
}

variable "enable_private_endpoint" {
  description = "컨트롤 플레인 공개 엔드포인트를 끔 (EKS endpoint_public_access=false 대응). kubectl 은 관리 VM 에서"
  type        = bool
  default     = true
}

variable "private_endpoint_enforcement_enabled" {
  description = "true 면 비공개 API 엔드포인트에도 master_authorized_networks_config 를 강제해 VPN 경유 외부 대역(AWS 등) 접근 차단"
  type        = bool
  default     = true
}

# -----------------------------------------------------------------------------
# 시스템 노드 풀 np-system (EKS ng-system 대응) — Argo CD·ESO 상주
# -----------------------------------------------------------------------------

variable "np_system_enabled" {
  description = "false 면 np-system 0대 (EKS eks_ng_system_enabled 대응). Cloud NAT 를 끄기 전에 먼저 내림"
  type        = bool
  default     = true
}

variable "np_system_node_count" {
  description = "np-system 노드 수 (Pilot Light: 1대)"
  type        = number
  default     = 1

  validation {
    condition     = var.np_system_node_count >= 0 && floor(var.np_system_node_count) == var.np_system_node_count
    error_message = "np_system_node_count 는 0 이상의 정수여야 합니다."
  }
}

variable "np_system_machine_type" {
  description = "np-system 머신 타입"
  type        = string
  default     = "e2-standard-2"
}

variable "np_system_taint" {
  description = "true 면 node-role=system:NoSchedule 테인트 (EKS ng_system_taint 대응). 켜려면 gitops platform/gcp 값에 toleration 추가 필요"
  type        = bool
  default     = false
}

# -----------------------------------------------------------------------------
# 앱 노드 풀 np-app (EKS Karpenter NodePool 대응) — 평소 0대, Cluster Autoscaler 자동 증설
# -----------------------------------------------------------------------------

variable "np_app_machine_type" {
  # 12/10: e2-standard-2 는 WAS request(750m) + GKE 기본 DaemonSet 몫 때문에 노드당 WAS 1개만 들어가 VM 1:1 배치와 같았음.
  # e2-standard-4(4 vCPU / 16 GiB)는 노드당 WAS(750m / 1536Mi) 4개 + WEB 수용 → DR 전환 때 0대에서 띄울 노드 수가 줄어듦.
  # e2-highcpu-4(4 GiB)는 WAS 2개도 메모리가 부족해 제외. Pilot Light 평소 0대라 상시 비용 변화는 없음 (DR 가동 시간만 과금)
  description = "np-app 머신 타입 (4 vCPU / 16 GiB, 노드당 WAS 최대 4개)"
  type        = string
  default     = "e2-standard-4"
}

variable "np_app_min_node_count" {
  description = "np-app 최소 노드 수 (Cluster Autoscaler). Pilot Light 평소 0대 유지"
  type        = number
  default     = 0

  validation {
    condition     = var.np_app_min_node_count >= 0 && var.np_app_min_node_count <= 15 && floor(var.np_app_min_node_count) == var.np_app_min_node_count
    error_message = "np_app_min_node_count 는 0~15 사이의 정수여야 합니다 (파드 대역 /20 = 노드 최대 16대, np-system 1대 제외)."
  }
}

variable "np_app_max_node_count" {
  # 12/10: e2-standard-4 전환으로 노드당 WAS 최대 4개 → 3대면 WAS 피크 6개 + WEB 6개 + 롤링 여유를 수용.
  # 6대 유지 시 최대 6 x 4 + np-system 2 = 26 vCPU 로 지역 CPU 할당량 초과 위험 → 3대(3 x 4 + 2 = 14 vCPU, 기존과 동일)
  description = "np-app 최대 노드 수 (Cluster Autoscaler). e2-standard-4 기준 노드당 WAS 4개, DR 피크 WAS 6개 + 롤링 여유 (파드 대역 /20 기준 최대 15)"
  type        = number
  default     = 3

  validation {
    condition     = var.np_app_max_node_count >= var.np_app_min_node_count && var.np_app_max_node_count <= 15 && floor(var.np_app_max_node_count) == var.np_app_max_node_count
    error_message = "np_app_max_node_count 는 np_app_min_node_count 이상 15 이하의 정수여야 합니다."
  }
}

variable "np_app_taint" {
  description = "true 면 node-role=app:NoSchedule 테인트. kube-system 파드가 np-app 에 올라가 0대 축소를 막는 것을 방지 (gitops overlays/gcp-prod toleration 필요)"
  type        = bool
  default     = true
}

variable "node_disk_size_gb" {
  description = "노드 부트 디스크 크기 (EKS ng_system_disk_size 와 같은 30GB)"
  type        = number
  default     = 30

  validation {
    condition     = var.node_disk_size_gb >= 10 && floor(var.node_disk_size_gb) == var.node_disk_size_gb
    error_message = "node_disk_size_gb 는 10 이상의 정수(GB)여야 합니다."
  }
}
