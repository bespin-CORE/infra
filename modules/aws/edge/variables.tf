# =============================================================================
# modules/aws/edge/variables.tf — 입력 변수 (공통 태그 변수 11개는 common_variables.tf)
# =============================================================================

variable "domain_name" {
  description = "Route 53 호스팅 영역 도메인 (콘솔로 만든 영역을 data 로 조회만 함)"
  type        = string
  default     = "bespin-core.cloud"
}

variable "cf_san_prefixes" {
  description = "CloudFront 인증서(us-east-1)·대체 도메인·Alias 레코드에 추가할 이름. 예: www → www.<도메인>. health-aws 는 Route 53 헬스체크 전용 이름(단순 Alias 유지, failover 금지)"
  type        = list(string)
  default     = ["www", "health-aws"]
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

variable "create_apex_www_alias" {
  description = <<-EOT
    true(기본): apex·www Alias A·AAAA 를 이 모듈이 만듦.
    false: apex·www 레코드를 만들지 않음 → aws/traffic 의 DR failover 레코드(apex Primary/Secondary, www → apex)가 맡음.
    CloudFront 대체 도메인·인증서에는 계속 포함되고, health-aws 등 나머지 Alias 는 그대로 만듦.
    true → false 전환은 apply 를 두 번에 나눔 (README "DR failover 레코드로 넘기기")
  EOT
  type        = bool
  default     = true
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

# -----------------------------------------------------------------------------
# WAF (waf.tf) — CloudFront 범위 Web ACL (us-east-1)
# -----------------------------------------------------------------------------
variable "enable_waf" {
  description = "CloudFront WAF Web ACL 생성 여부. 배포(create_cloudfront)가 있으면 자동 연결"
  type        = bool
  default     = true
}

variable "waf_mode" {
  description = "count: 차단 없이 집계·로그만 (오탐 확인 기간), block: 규칙대로 차단"
  type        = string
  default     = "count"

  validation {
    condition     = contains(["count", "block"], var.waf_mode)
    error_message = "waf_mode 는 count 또는 block 입니다."
  }

  # block 은 로그로 오탐을 확인할 수 있을 때만 허용 (로그 없이 차단하면 막힌 정상 요청을 볼 수 없음)
  validation {
    condition     = var.waf_mode == "count" || var.waf_logging_enabled
    error_message = "waf_mode = block 은 waf_logging_enabled = true (WAF 로그 버킷 연결) 일 때만 사용할 수 있습니다."
  }
}

variable "waf_rate_limit_mode" {
  description = "요청 수 제한 규칙 동작. count: 집계·로그만, block: 429 대기 페이지로 차단. 관리형 규칙(waf_mode)과 따로 바꿈 (부하 테스트 뒤 block 동작만 짧게 확인할 수 있게)"
  type        = string
  default     = "count"

  validation {
    condition     = contains(["count", "block"], var.waf_rate_limit_mode)
    error_message = "waf_rate_limit_mode 는 count 또는 block 입니다."
  }

  validation {
    condition     = var.waf_rate_limit_mode == "count" || var.waf_logging_enabled
    error_message = "waf_rate_limit_mode = block 은 waf_logging_enabled = true 일 때만 사용할 수 있습니다."
  }

  validation {
    condition     = var.waf_rate_limit_mode == "count" || var.notice_bucket_name != null
    error_message = "waf_rate_limit_mode = block 은 429 대기 페이지를 제공할 notice_bucket_name 이 필요합니다."
  }
}

variable "waf_rate_limit_window_sec" {
  description = "요청 수를 세는 구간(초). 60·120·300·600 중 하나"
  type        = number
  default     = 60

  validation {
    condition     = contains([60, 120, 300, 600], var.waf_rate_limit_window_sec)
    error_message = "waf_rate_limit_window_sec 는 60, 120, 300, 600 중 하나입니다."
  }
}

variable "waf_rate_limit_per_ip" {
  description = "IP 하나가 구간 안에 보낼 수 있는 요청 수 (최소 10). 기본 300(60초): 페이지 한 번에 요청이 4~5건이라 활발한 사용자 1명이 1분에 약 100건, 한 IP 뒤 여러 명(병원 등)까지 3배 여유"
  type        = number
  default     = 300

  validation {
    condition     = var.waf_rate_limit_per_ip >= 10
    error_message = "waf_rate_limit_per_ip 는 10 이상입니다."
  }
}

variable "waf_rate_limit_total" {
  description = "전체(모든 IP 합계) 구간 안 요청 수 한도 (최소 10). 기본 72000(60초) = 1,200 RPS: k6 18차(12/12)에서 ramp·spike·45분 유지를 모두 통과한 운영 목표. 한계는 약 1,300 RPS(넘으면 확장이 부하를 못 따라감)라 그 바로 아래. 이보다 많으면 429 대기 페이지"
  type        = number
  default     = 72000

  validation {
    condition     = var.waf_rate_limit_total >= 10
    error_message = "waf_rate_limit_total 는 10 이상입니다."
  }
}

variable "waf_exempt_cidrs" {
  description = "WAF 규칙을 모두 건너뛰는 출발지 IPv4 CIDR (부하 테스트 k6 출발지). 비우면 IP 세트·예외 규칙 없음. 공개 레포라 값은 -var·tfvars 로만 넘김"
  type        = list(string)
  default     = []
  sensitive   = true

  validation {
    condition     = alltrue([for c in var.waf_exempt_cidrs : can(cidrnetmask(c))])
    error_message = "waf_exempt_cidrs 는 IPv4 CIDR(예: x.x.x.x/32) 목록입니다."
  }
}

variable "waf_logging_enabled" {
  description = "WAF 로그(S3) 설정 여부. true 면 waf_log_bucket_arn 필수. count 결정용이라 plan 때 정해지는 값만 넣음"
  type        = bool
  default     = false
}

variable "waf_log_bucket_arn" {
  description = "module.traffic.waf_logs_bucket_arn (us-east-1, aws-waf-logs-*). waf_logging_enabled = true 일 때 사용"
  type        = string
  default     = null
}

variable "waf_login_rate_limit" {
  description = "POST /login 을 IP 하나가 구간 안에 보낼 수 있는 횟수 (최소 10). 기본 20(5분): 정상 사용자는 5분에 20번 로그인하지 않음. 비밀번호 대입 방어. waf_rate_limit_mode 와 같은 모드로 count·block"
  type        = number
  default     = 20

  validation {
    condition     = var.waf_login_rate_limit >= 10
    error_message = "waf_login_rate_limit 는 10 이상입니다."
  }
}

variable "waf_login_rate_limit_window_sec" {
  description = "로그인 시도 수를 세는 구간(초). 60·120·300·600 중 하나"
  type        = number
  default     = 300

  validation {
    condition     = contains([60, 120, 300, 600], var.waf_login_rate_limit_window_sec)
    error_message = "waf_login_rate_limit_window_sec 는 60, 120, 300, 600 중 하나입니다."
  }
}
