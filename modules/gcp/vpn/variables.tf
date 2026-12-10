# 모듈 전용 입력. 공통 변수 11개는 common_variables.tf

variable "gcp_region" {
  description = "HA VPN·Cloud Router 리전 (VPC 서브넷과 같은 리전)"
  type        = string
}

variable "network_id" {
  description = "modules/gcp/vpc 출력 network_id"
  type        = string
}

variable "gcp_router_asn" {
  description = "Cloud Router BGP ASN (사설 16비트 64512~65534). AWS 고객 게이트웨이 bgp_asn 과 같은 값"
  type        = number

  validation {
    condition     = var.gcp_router_asn >= 64512 && var.gcp_router_asn <= 65534
    error_message = "gcp_router_asn 은 사설 ASN(64512~65534)이어야 합니다."
  }
}

variable "aws_asn" {
  description = "AWS 가상 프라이빗 게이트웨이(VGW) amazon_side_asn"
  type        = number

  validation {
    condition     = var.aws_asn >= 64512 && var.aws_asn <= 65534
    error_message = "aws_asn 은 사설 ASN(64512~65534)이어야 합니다."
  }
}

variable "extra_advertised_ranges" {
  description = "ALL_SUBNETS 외에 AWS 로 광고할 대역 (PSA 등 피어링 대역)"
  type = list(object({
    range       = string
    description = string
  }))
  default = []

  validation {
    condition     = alltrue([for r in var.extra_advertised_ranges : can(cidrhost(r.range, 0))])
    error_message = "extra_advertised_ranges.range 는 CIDR 형식이어야 합니다."
  }
}

# envs/aws-prod 출력 vpn_tunnels_for_gcp 를 그대로 옮긴 값 (버킷 tfvars)
# - 순서 고정: [연결 a 터널1, 연결 a 터널2, 연결 b 터널1, 연결 b 터널2]
# - 빈 목록이면 1단계(게이트웨이·라우터만)
variable "aws_tunnels" {
  description = "AWS VPN 터널 정보 (outside_ip·vgw_inside_ip·cgw_inside_ip). 비우면 터널 미생성"
  type = list(object({
    outside_ip    = string
    vgw_inside_ip = string
    cgw_inside_ip = string
  }))
  default = []

  validation {
    condition     = contains([0, 2, 4], length(var.aws_tunnels))
    error_message = "aws_tunnels 는 0개(1단계), 2개(연결 1개) 또는 4개(연결 2개)여야 합니다."
  }

  validation {
    condition = alltrue([
      for t in var.aws_tunnels :
      can(cidrhost("${t.outside_ip}/32", 0)) &&
      can(cidrhost("${t.vgw_inside_ip}/30", 0)) &&
      startswith(t.vgw_inside_ip, "169.254.") &&
      startswith(t.cgw_inside_ip, "169.254.")
    ])
    error_message = "outside_ip 는 IPv4, vgw_inside_ip·cgw_inside_ip 는 169.254.0.0/16 대역이어야 합니다."
  }
}

# 터널별 PSK. aws_tunnels 와 같은 순서·같은 개수. 코드·PR 에 넣지 않음
# - 1단계(aws_tunnels 빈 목록)는 개수 검사를 건너뜀 → PSK 가 미리 들어 있어도 1단계 apply 가 실패하지 않음
variable "shared_secrets" {
  description = "터널별 사전 공유 키 (AWS tunnelN_preshared_key 와 같은 값, aws_tunnels 순서)"
  type        = list(string)
  default     = []
  sensitive   = true

  validation {
    condition     = alltrue([for s in var.shared_secrets : length(s) >= 8 && length(s) <= 64])
    error_message = "PSK 는 8~64자여야 합니다."
  }

  validation {
    condition     = length(var.aws_tunnels) == 0 || length(var.shared_secrets) == length(var.aws_tunnels)
    error_message = "shared_secrets 는 aws_tunnels 와 개수가 같아야 합니다 (터널마다 PSK 1개)."
  }
}

variable "shared_secrets_version" {
  description = "PSK 변경 표시 번호 (write-only 라 값이 바뀌어도 Terraform 이 모름 → PSK 를 바꿀 때 1씩 올림)"
  type        = number
  default     = 1
}

variable "aws_vpc_cidr" {
  description = "AWS VPC 대역 (ICMP 허용 출발지)"
  type        = string

  validation {
    condition     = can(cidrhost(var.aws_vpc_cidr, 0))
    error_message = "aws_vpc_cidr 는 CIDR 형식이어야 합니다."
  }
}

variable "allow_icmp_from_aws" {
  description = "AWS VPC → GCP ICMP 허용 (VPN 연결 확인용)"
  type        = bool
  default     = true
}

# Cloud Monitoring 알림 채널 (monitoring.tf). 비우면 해당 알림 정책 미생성
variable "critical_notification_channels" {
  description = "모든 터널 끊김(Critical) 알림 채널 ID 목록 (projects/<id>/notificationChannels/<번호>)"
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for c in var.critical_notification_channels : can(regex("^projects/[^/]+/notificationChannels/[0-9]+$", c))])
    error_message = "critical_notification_channels 는 projects/<project>/notificationChannels/<번호> 형식이어야 합니다."
  }
}

variable "warning_notification_channels" {
  description = "일부 터널 끊김(Warning, 이중화 저하) 알림 채널 ID 목록 (projects/<id>/notificationChannels/<번호>)"
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for c in var.warning_notification_channels : can(regex("^projects/[^/]+/notificationChannels/[0-9]+$", c))])
    error_message = "warning_notification_channels 는 projects/<project>/notificationChannels/<번호> 형식이어야 합니다."
  }
}
