# 대역 계획·앱 /22 PoC 확인 필요: README "CIDR"
variable "vpc_cidr" {
  description = "VPC 대역"
  type        = string
  default     = "10.10.0.0/20"
}

variable "enable_nat" {
  description = "NAT 게이트웨이 생성 여부. false면 NAT만 지우고 EIP(공인 IP)는 남김 → 다시 true로 켜면 같은 공인·사설 IP로 생성"
  type        = bool
  default     = true
}

variable "nat_private_ips" {
  description = "NAT 사설 IP 고정 (키: 2a, 2c). 퍼블릭 서브넷 대역 안의 값"
  type        = map(string)
  default = {
    "2a" = "10.10.0.133"
    "2c" = "10.10.1.186"
  }
}

variable "subnet_cidrs" {
  description = "서브넷 대역 (키: pub_2a, pub_2c, app_2a, app_2c, db_2a, db_2c)"
  type        = map(string)
  default = {
    pub_2a = "10.10.0.0/24"
    pub_2c = "10.10.1.0/24"
    app_2a = "10.10.4.0/22"
    app_2c = "10.10.8.0/22"
    db_2a  = "10.10.2.0/24"
    db_2c  = "10.10.3.0/24"
  }
}

variable "enable_mgmt_ec2" {
  description = "관리 EC2 인스턴스 생성 여부 (SG·IAM 역할은 항상 만듦)"
  type        = bool
  default     = true
}

variable "mgmt_instance_type" {
  type    = string
  default = "t3.micro"
}

variable "mgmt_root_volume_size_gb" {
  description = "루트 gp3 크기 (GiB)"
  type        = number
  default     = 30
}

variable "mgmt_user_data" {
  description = "최초 부팅 스크립트 (scripts/setup-mgmt-ec2.sh). null 이면 없음. 바꿔도 기존 인스턴스에는 적용 안 됨 (ignore_changes)"
  type        = string
  default     = null
}

variable "mgmt_extra_managed_policy_arns" {
  description = "관리 EC2 역할에 추가로 붙일 AWS 관리형 정책 ARN (기본: SSM + eks:DescribeCluster 만)"
  type        = list(string)
  default     = []
}

# 장애 주입 (dns_firewall.tf). DR 리허설 전용
variable "dns_fault_block_domains" {
  description = "장애 주입 때 NXDOMAIN 으로 막을 도메인 (보통 RDS 주소 하나). 빈 목록이면 규칙 그룹을 만들지 않음"
  type        = list(string)
  default     = []
}

variable "dns_fault_injection_enabled" {
  description = "true면 장애 주입 규칙 그룹을 VPC에 연결 (RDS 이름 조회 차단). 리허설 때만 켜고 끝나면 false"
  type        = bool
  default     = false

  validation {
    condition     = !var.dns_fault_injection_enabled || length(var.dns_fault_block_domains) > 0
    error_message = "dns_fault_injection_enabled = true 는 dns_fault_block_domains 가 있을 때만 쓸 수 있습니다."
  }
}
