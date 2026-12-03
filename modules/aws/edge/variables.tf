# =============================================================================
# modules/aws/edge/variables.tf — 입력 변수 (공통 태그 변수 11개는 common_variables.tf)
# =============================================================================

variable "domain_name" {
  description = "Route 53 호스팅 영역 도메인 (콘솔로 만든 영역을 data 로 조회만 함)"
  type        = string
  default     = "bespin-core.cloud"
}

variable "cf_san_prefixes" {
  description = "CloudFront 인증서(us-east-1)·Alias 레코드에 추가할 이름. 예: www → www.<도메인>"
  type        = list(string)
  default     = ["www"]
}

variable "alb_san_prefixes" {
  description = "ALB 인증서(서울) 추가 이름. gitops Ingress spec.tls.hosts + CloudFront Alias 와 맞춰야 LBC·CloudFront 가 인증서를 씀"
  type        = list(string)
  default     = ["www", "health-aws"]
}

# -----------------------------------------------------------------------------
# ALB 보안 그룹
# -----------------------------------------------------------------------------
variable "vpc_id" {
  description = "module.vpc.vpc_id"
  type        = string
}

variable "vpc_cidr" {
  description = "module.vpc.vpc_cidr. ALB → web 파드(target-type: ip) 아웃바운드 대상"
  type        = string
}

variable "app_port" {
  description = "ALB 가 연결하는 web 파드 포트 (gitops base/web containerPort)"
  type        = number
  default     = 80
}

# -----------------------------------------------------------------------------
# 503 공지 페이지 (modules/aws/traffic 의 notice 버킷)
# -----------------------------------------------------------------------------
variable "notice_bucket_name" {
  description = "module.traffic.notice_bucket_name (us-east-1). null 이면 공지 페이지 연결 생략"
  type        = string
  default     = null
}

variable "notice_bucket_arn" {
  description = "module.traffic.notice_bucket_arn"
  type        = string
  default     = null
}

# -----------------------------------------------------------------------------
# CloudFront 2단계
#   1차 apply: false (ACM 2개·DNS 검증·ALB SG·공지 OAC)
#   gitops Ingress 배포 → LBC 가 내부 ALB(names.alb) 생성
#   2차 apply: true  (VPC origin·배포·ALB SG 인바운드·공지 버킷 정책·Alias 레코드)
# -----------------------------------------------------------------------------
variable "create_cloudfront" {
  description = "ALB(names.alb)가 만들어진 뒤 true. ALB 가 없으면 data aws_lb 조회가 실패함"
  type        = bool
  default     = false
}

# -----------------------------------------------------------------------------
# 운영 도구 내부 진입 (ops.tf, B안)
# -----------------------------------------------------------------------------
variable "ops_subdomain" {
  description = "운영 도구 하위 도메인. PHZ <ops_subdomain>.<domain_name>, ACM *.<ops_subdomain>.<domain_name>"
  type        = string
  default     = "ops"
}

variable "ops_allowed_security_group_ids" {
  description = "운영 ALB 443 을 허용할 출발지 SG. 키는 규칙 이름 (예: { mgmt = module.vpc.mgmt_sg_id })"
  type        = map(string)
  default     = {}
}

variable "ops_allowed_cidrs" {
  description = "운영 ALB 443 을 허용할 출발지 CIDR (VPN 클라이언트 대역 등). 키는 규칙 이름. 0.0.0.0/0 금지"
  type        = map(string)
  default     = {}

  validation {
    condition     = !contains(values(var.ops_allowed_cidrs), "0.0.0.0/0")
    error_message = "운영 ALB 는 내부 전용이라 0.0.0.0/0 은 허용하지 않습니다."
  }
}

variable "ops_target_ports" {
  description = "운영 ALB → 운영 도구 파드 포트 (target-type ip). Grafana 3000, Argo CD server 8080"
  type        = list(number)
  default     = [3000, 8080]
}

variable "create_ops_dns" {
  description = "운영 ALB(LBC 생성)가 만들어진 뒤 true → PHZ 와일드카드 *.ops 레코드 생성. ALB 가 없으면 data aws_lb 조회 실패"
  type        = bool
  default     = false
}
