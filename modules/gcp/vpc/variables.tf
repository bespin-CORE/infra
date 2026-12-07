# 대역 계획: README "CIDR". AWS(10.10.0.0/20, EKS 서비스 172.20.0.0/16)와 겹치지 않아야 함
# - 값은 모두 변수라 확정안이 바뀌면 루트 tfvars 로 덮어씀

variable "gcp_region" {
  description = "GCP 리전 (서브넷·Cloud NAT 위치)"
  type        = string
  default     = "asia-northeast3"
}

variable "app_subnet_cidr" {
  description = "앱 서브넷(GKE 노드) 기본 대역"
  type        = string
  default     = "10.20.0.0/22"

  validation {
    condition     = can(cidrhost(var.app_subnet_cidr, 0))
    error_message = "app_subnet_cidr 는 CIDR 형식이어야 합니다."
  }
}

variable "gke_pods_cidr" {
  description = "GKE 파드 보조 대역. 노드마다 /24(최대 파드 110 기본)를 떼어 가므로 /20 = 노드 최대 16대"
  type        = string
  default     = "10.21.0.0/20"

  validation {
    condition     = can(cidrhost(var.gke_pods_cidr, 0))
    error_message = "gke_pods_cidr 는 CIDR 형식이어야 합니다."
  }
}

# null 이면 서비스 보조 대역을 만들지 않고 GKE 관리형 기본 대역(34.118.224.0/20)을 씀
variable "gke_services_cidr" {
  description = "GKE 서비스 보조 대역. null 이면 만들지 않음 (GKE 관리형 기본 대역 사용)"
  type        = string
  default     = "10.22.0.0/20"

  validation {
    condition     = var.gke_services_cidr == null || can(cidrhost(var.gke_services_cidr, 0))
    error_message = "gke_services_cidr 는 null 이거나 CIDR 형식이어야 합니다."
  }
}

variable "mgmt_subnet_cidr" {
  description = "관리 서브넷(관리 VM) 대역"
  type        = string
  default     = "10.20.4.0/24"

  validation {
    condition     = can(cidrhost(var.mgmt_subnet_cidr, 0))
    error_message = "mgmt_subnet_cidr 는 CIDR 형식이어야 합니다."
  }
}

# Cloud SQL 비공개 IP 용 Private Services Access 예약 대역
# - AWS 쪽 RDS SG 3306 허용·VPN BGP 광고 대상이라 envs/aws-prod tfvars 로 같은 값을 넘김
variable "psa_cidr" {
  description = "Private Services Access 예약 대역 (Cloud SQL·DMS)"
  type        = string
  default     = "10.30.0.0/20"

  validation {
    condition     = can(cidrhost(var.psa_cidr, 0)) && tonumber(split("/", var.psa_cidr)[1]) <= 24
    error_message = "psa_cidr 는 /24 이하(더 넓은) CIDR 이어야 합니다."
  }
}

variable "enable_nat" {
  description = "Cloud NAT 생성 여부. false 면 NAT 만 지움 (라우터는 유지). 끄기 전에 GKE 노드가 외부 이미지를 받지 않는지 확인"
  type        = bool
  default     = true
}

variable "lb_health_check_ports" {
  description = "GCP LB 헬스체크 프로버에 여는 파드 컨테이너 포트. NEG exposed_ports·traffic 헬스체크 포트와 같아야 함 (web nginx /healthz = 80)"
  type        = list(string)
  default     = ["80"]
}

variable "enable_mgmt_vm" {
  description = "관리 VM 생성 여부 (서브넷·방화벽은 항상 만듦)"
  type        = bool
  default     = true
}

variable "mgmt_vm_zone" {
  description = "관리 VM 존. null 이면 gcp_region 의 \"-a\" 존(예: asia-northeast3-a). 지정할 때는 gcp_region 안의 존이어야 함 (관리 서브넷이 gcp_region 에 있으므로)"
  type        = string
  default     = null

  validation {
    condition     = var.mgmt_vm_zone == null || startswith(coalesce(var.mgmt_vm_zone, "-"), "${var.gcp_region}-")
    error_message = "mgmt_vm_zone 은 gcp_region 안의 존이어야 합니다 (예: gcp_region = asia-northeast3 → asia-northeast3-a)."
  }
}

variable "mgmt_vm_machine_type" {
  description = "관리 VM 머신 타입"
  type        = string
  default     = "e2-small"
}

variable "mgmt_vm_disk_size_gb" {
  description = "관리 VM 부트 디스크 크기 (GB)"
  type        = number
  default     = 20
}

# null(기본): Terraform 이 전원 상태를 관리하지 않음 → 콘솔·gcloud 로 중지해도 plan 차이 없음
# "RUNNING"/"TERMINATED": 코드로 전원 상태를 강제할 때만 지정
variable "mgmt_vm_desired_status" {
  description = "관리 VM 전원 상태. null 이면 관리하지 않음 (평소 사람이 중지·시작)"
  type        = string
  default     = null

  validation {
    condition     = var.mgmt_vm_desired_status == null || contains(["RUNNING", "TERMINATED"], coalesce(var.mgmt_vm_desired_status, "x"))
    error_message = "mgmt_vm_desired_status 는 null, RUNNING, TERMINATED 중 하나여야 합니다."
  }
}

variable "mgmt_vm_startup_script" {
  description = "관리 VM 최초 부팅 스크립트 (kubectl·gke-gcloud-auth-plugin 설치 등). null 이면 없음"
  type        = string
  default     = null
}
