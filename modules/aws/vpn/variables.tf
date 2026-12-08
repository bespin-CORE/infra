# 모듈 전용 입력. 공통 변수 11개는 common_variables.tf

variable "vpc_id" {
  description = "modules/aws/vpc 출력 vpc_id"
  type        = string
}

variable "propagation_route_table_ids" {
  description = "VGW 경로를 전파할 라우트 테이블 (키는 규칙 이름, 예: { db = \"rtb-..\" })"
  type        = map(string)
  default     = {}
}

variable "amazon_side_asn" {
  description = "VGW BGP ASN (사설 64512~65534). GCP 쪽 aws_asn 과 같은 값"
  type        = number
  default     = 64512

  validation {
    condition     = var.amazon_side_asn >= 64512 && var.amazon_side_asn <= 65534
    error_message = "amazon_side_asn 은 사설 ASN(64512~65534)이어야 합니다."
  }
}

variable "gcp_router_asn" {
  description = "GCP Cloud Router ASN (고객 게이트웨이 bgp_asn)"
  type        = number

  validation {
    condition     = var.gcp_router_asn >= 64512 && var.gcp_router_asn <= 65534 && var.gcp_router_asn != var.amazon_side_asn
    error_message = "gcp_router_asn 은 사설 ASN(64512~65534)이고 amazon_side_asn 과 달라야 합니다."
  }
}

variable "connection_count" {
  description = "VPN 연결 수. 1 = 터널 2개(GCP HA VPN 인터페이스 0 만 사용), 2 = 터널 4개(GCP 의 99.99% SLA 구성)"
  type        = number
  default     = 2

  validation {
    condition     = contains([1, 2], var.connection_count)
    error_message = "connection_count 는 1 또는 2 여야 합니다."
  }
}

# envs/gcp-prod 출력 vpn_ha_vpn_interface_ips (버킷 tfvars). 비우면 VGW 만 생성
variable "gcp_interface_ips" {
  description = "GCP HA VPN 인터페이스 공인 IP [id 0, id 1] (연결 a ↔ 0, b ↔ 1). 비우면 VPN 연결 미생성"
  type        = list(string)
  default     = []

  validation {
    condition     = length(var.gcp_interface_ips) == 0 || length(var.gcp_interface_ips) == 2
    error_message = "gcp_interface_ips 는 0개 또는 2개(HA VPN 인터페이스 0·1)여야 합니다."
  }

  validation {
    condition     = alltrue([for ip in var.gcp_interface_ips : can(cidrhost("${ip}/32", 0))])
    error_message = "gcp_interface_ips 는 IPv4 주소여야 합니다."
  }
}

# 터널 내부 /30 (BGP 주소). 순서 [a1, a2, b1, b2]. AWS 쪽 .1, GCP 쪽 .2
# - AWS 예약 /30 은 사용 불가: 169.254.0.0/30 ~ 169.254.5.0/30, 169.254.169.252/30 (그 밖의 169.254.0~5.x /30 은 사용 가능)
variable "inside_cidrs" {
  description = "터널 내부 /30 4개 (169.254.0.0/16, 연결 1개면 앞 2개만 사용)"
  type        = list(string)

  validation {
    condition     = length(var.inside_cidrs) == 4 && length(distinct(var.inside_cidrs)) == 4
    error_message = "inside_cidrs 는 서로 다른 /30 4개여야 합니다."
  }

  validation {
    condition = alltrue([
      for c in var.inside_cidrs :
      can(cidrhost(c, 0)) &&
      endswith(c, "/30") &&
      startswith(c, "169.254.") &&
      !contains([
        "169.254.0.0/30", "169.254.1.0/30", "169.254.2.0/30",
        "169.254.3.0/30", "169.254.4.0/30", "169.254.5.0/30",
        "169.254.169.252/30",
      ], c)
    ])
    error_message = "inside_cidrs 는 169.254.0.0/16 안의 /30 이어야 하고, AWS 예약 /30(169.254.0.0/30~169.254.5.0/30, 169.254.169.252/30)은 쓸 수 없습니다."
  }
}

# 터널별 PSK. inside_cidrs 와 같은 순서. 코드·PR 에 넣지 않음
# - AWS 규칙: 8~64자, 영문·숫자·.·_ 만, 0 으로 시작 불가
variable "preshared_keys" {
  description = "터널별 사전 공유 키, 터널 수(connection_count × 2)만큼 (GCP shared_secrets 와 같은 값). VPN 연결을 만들 때만 필요"
  type        = list(string)
  default     = []
  sensitive   = true

  validation {
    condition = alltrue([
      for k in var.preshared_keys :
      can(regex("^[A-Za-z1-9._][A-Za-z0-9._]{7,63}$", k))
    ])
    error_message = "PSK 는 8~64자, 영문·숫자·.·_ 만 쓸 수 있고 0 으로 시작할 수 없습니다."
  }

  validation {
    condition     = length(var.gcp_interface_ips) == 0 || length(var.preshared_keys) >= var.connection_count * 2
    error_message = "VPN 연결을 만들려면 preshared_keys 가 터널 수(connection_count × 2)만큼 있어야 합니다."
  }
}
