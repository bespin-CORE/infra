# =============================================================================
# modules/gcp/traffic/variables.tf — GCP 외부 HTTPS LB·공지 버킷·인증서 입력
# =============================================================================

variable "gcp_project_id" {
  description = "대상 GCP 프로젝트 ID (루트 var.gcp_project_id)"
  type        = string
}

variable "domain_name" {
  description = "서비스 대표 도메인 (Certificate Manager 인증서 기본 도메인). Route 53 도메인과 일치"
  type        = string
  default     = "bespin-core.cloud"
}

variable "san_prefixes" {
  description = "추가 SAN 접두사 목록 (예: [\"www\"] → www.<domain_name>)"
  type        = list(string)
  default     = ["www"]

  # 접두사가 DNS 인증·Map Entry 리소스 이름 끝에 그대로 붙음
  # - 여기서는 문자 규칙만 확인하고, 전체 이름 길이(project 길이 포함)는 main.tf precondition 에서 확인
  validation {
    condition = alltrue([
      for prefix in var.san_prefixes : can(regex("^[a-z]([a-z0-9-]*[a-z0-9])?$", prefix))
    ])
    error_message = "san_prefixes 는 소문자로 시작하는 DNS 라벨(소문자·숫자·하이픈, 하이픈으로 끝나지 않음)이어야 합니다."
  }

  validation {
    condition     = !contains(var.san_prefixes, "apex")
    error_message = "\"apex\" 는 기본 도메인용 예약 키라 san_prefixes 에 쓸 수 없습니다."
  }
}

# -----------------------------------------------------------------------------
# 공지 버킷 (평소·DR 전환 대기 중 기본 경로)
# -----------------------------------------------------------------------------

variable "notice_bucket_location" {
  description = "공지 페이지 GCS 버킷 위치"
  type        = string
  default     = "ASIA-NORTHEAST3"
}

variable "enable_notice_cdn" {
  description = "공지 페이지 Backend Bucket 에 Cloud CDN 활성화 여부"
  type        = bool
  default     = true
}

variable "notice_cache_control" {
  description = "공지 페이지 index.html Cache-Control (전환 후 빠른 반영을 위해 단기 캐시 권장)"
  type        = string
  default     = "public, max-age=60"
}

variable "notice_force_destroy" {
  description = "destroy 시 공지 버킷 내 객체가 있어도 삭제 허용"
  type        = bool
  default     = true
}

# -----------------------------------------------------------------------------
# GKE WEB NEG 백엔드 연동 (Phase 2) 및 전환 스위치
# -----------------------------------------------------------------------------

variable "enable_app_backend" {
  description = "true 면 GKE vetcore-web 독립형 NEG 를 조회해 백엔드 서비스·헬스체크를 생성 (GKE + gitops 배포 후)"
  type        = bool
  default     = false
}

variable "serve_app" {
  description = "true 면 HTTPS LB 기본 경로를 공지 버킷 → GKE WEB 백엔드 서비스로 전환 (enable_app_backend = true 필요)"
  type        = bool
  default     = false
}

variable "web_neg_name" {
  description = "GKE vetcore-web Service 어노테이션이 생성하는 독립형 NEG 이름 (gitops overlays/gcp-prod/service-neg-patch.yaml)"
  type        = string
  default     = "vetcore-gcp-prod-pri-app-neg-web"
}

variable "web_neg_zone" {
  description = "GKE 클러스터·NEG 존 (GKE location 과 일치)"
  type        = string
  default     = "asia-northeast3-a"
}

variable "app_port" {
  description = "WEB 파드 헬스체크 포트 (nginx /healthz = 80, vpc allow_hc 방화벽 포트와 일치)"
  type        = number
  default     = 80
}

variable "health_check_path" {
  description = "WEB 파드 헬스체크 경로 (nginx location = /healthz)"
  type        = string
  default     = "/healthz"
}

variable "max_rate_per_endpoint" {
  description = "독립형 NEG 엔드포인트(WEB 파드)당 최대 RPS 용량 기준"
  type        = number
  default     = 1000

  validation {
    condition     = var.max_rate_per_endpoint > 0 && floor(var.max_rate_per_endpoint) == var.max_rate_per_endpoint
    error_message = "max_rate_per_endpoint 는 1 이상의 정수여야 합니다."
  }
}

variable "session_affinity_ttl_sec" {
  description = "GCP LB GENERATED_COOKIE 세션 어피니티 TTL(초). WAS Service ClientIP(1800초)와 맞춤"
  type        = number
  default     = 1800
}

variable "cloud_armor_policy_self_link" {
  description = "백엔드 서비스에 연결할 Cloud Armor 보안 정책 self_link (선택 사항, null 이면 미연결)"
  type        = string
  default     = null
}

variable "enable_armor" {
  description = "Cloud Armor 보안 정책(armor.tf) 생성·연결 여부. true 면 GKE 앱 백엔드 서비스에 이 정책을 연결 (cloud_armor_policy_self_link 와 같이 쓸 수 없음)"
  type        = bool
  default     = true
}

variable "armor_mode" {
  description = "Cloud Armor 동작 모드. preview: 차단 없이 로그만 (오탐 확인 기간, AWS waf_mode = count 와 같음), enforce: 403 차단"
  type        = string
  default     = "preview"

  validation {
    condition     = contains(["preview", "enforce"], var.armor_mode)
    error_message = "armor_mode 는 preview 또는 enforce 입니다."
  }
}

variable "armor_rate_limit_mode" {
  description = "요청 수 제한 규칙 동작. preview: 로그만, enforce: 429 대기 페이지로 차단. WAF 규칙(armor_mode)과 따로 바꿈 (부하 테스트 뒤 차단 동작만 짧게 확인할 수 있게)"
  type        = string
  default     = "preview"

  validation {
    condition     = contains(["preview", "enforce"], var.armor_rate_limit_mode)
    error_message = "armor_rate_limit_mode 는 preview 또는 enforce 입니다."
  }
}

variable "armor_rate_limit_interval_sec" {
  description = "요청 수를 세는 구간(초). Cloud Armor 허용 값 중 하나 (AWS WAF 와 맞춰 기본 60)"
  type        = number
  default     = 60

  validation {
    condition     = contains([10, 30, 60, 120, 180, 240, 300, 600, 900, 1200, 1800, 2700, 3600], var.armor_rate_limit_interval_sec)
    error_message = "armor_rate_limit_interval_sec 는 10, 30, 60, 120, 180, 240, 300, 600, 900, 1200, 1800, 2700, 3600 중 하나입니다."
  }
}

variable "armor_rate_limit_per_ip" {
  description = "IP 하나가 구간 안에 보낼 수 있는 요청 수. 기본 300(60초): 페이지 한 번에 요청이 4~5건이라 활발한 사용자 1명이 1분에 약 100건, 한 IP 뒤 여러 명(병원 등)까지 3배 여유 (AWS WAF 와 같은 값)"
  type        = number
  default     = 300
}

variable "armor_exempt_cidrs" {
  description = "Cloud Armor 규칙을 모두 건너뛰는 출발지 IPv4 CIDR (부하 테스트 k6 출발지). 비우면 예외 규칙 없음. 공개 레포라 값은 -var·tfvars 로만 넘김"
  type        = list(string)
  default     = []
  sensitive   = true

  validation {
    condition     = length(var.armor_exempt_cidrs) <= 10 && alltrue([for c in var.armor_exempt_cidrs : can(cidrnetmask(c))])
    error_message = "armor_exempt_cidrs 는 IPv4 CIDR(예: x.x.x.x/32) 10개 이하입니다 (Cloud Armor 규칙 하나의 src_ip_ranges 한도)."
  }
}

variable "armor_rate_limit_total" {
  description = "전체(모든 요청 합계) 구간 안 요청 수 한도. 기본 30000(60초) = 500 RPS: GCP k6 실측(12/11, WEB 2·WAS 2) 조회 500 RPS 에러 0%·p95 18ms, 예약 포함 약 600 RPS 에서 포화. 확장 순서(WAS 먼저 → Ready → WEB)를 지킨 재측정(k6 2차) 뒤 올림"
  type        = number
  default     = 30000
}

# -----------------------------------------------------------------------------
# Cloud Monitoring Uptime Check·알림 (monitoring.tf)
# -----------------------------------------------------------------------------

variable "enable_uptime_check" {
  description = "dr.<domain> 앱 Uptime Check 생성 여부. Pilot Light 대기(WEB 파드 0개) 중에는 503 이라 false 유지, DR 전환 후 true (enable_app_backend = true 일 때만 생성)"
  type        = bool
  default     = false
}

variable "uptime_check_host" {
  description = "Uptime Check 대상 호스트 (null 이면 dr.<domain_name>)"
  type        = string
  default     = null
}

variable "uptime_check_path" {
  description = "Uptime Check 경로 (WEB nginx 헬스 경로와 같게)"
  type        = string
  default     = "/healthz"
}

variable "alert_notification_channels" {
  description = "Uptime Check 실패 알림을 받을 Cloud Monitoring 알림 채널 ID 목록 (projects/<id>/notificationChannels/<번호>). 비우면 알림 정책 미생성"
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for c in var.alert_notification_channels : can(regex("^projects/[^/]+/notificationChannels/[0-9]+$", c))])
    error_message = "alert_notification_channels 는 projects/<project>/notificationChannels/<번호> 형식이어야 합니다."
  }
}

variable "armor_login_rate_limit" {
  description = "POST /login 을 IP 하나가 구간 안에 보낼 수 있는 횟수. 기본 20(5분): 정상 사용자는 5분에 20번 로그인하지 않음. 비밀번호 대입 방어. armor_rate_limit_mode 와 같은 모드로 preview·enforce"
  type        = number
  default     = 20

  validation {
    condition     = var.armor_login_rate_limit >= 1
    error_message = "armor_login_rate_limit 는 1 이상입니다."
  }
}

variable "armor_login_rate_limit_interval_sec" {
  description = "로그인 시도 수를 세는 구간(초). Cloud Armor 허용 값 중 하나 (기본 300)"
  type        = number
  default     = 300

  validation {
    condition     = contains([10, 30, 60, 120, 180, 240, 300, 600, 900, 1200, 1800, 2700, 3600], var.armor_login_rate_limit_interval_sec)
    error_message = "armor_login_rate_limit_interval_sec 는 10, 30, 60, 120, 180, 240, 300, 600, 900, 1200, 1800, 2700, 3600 중 하나입니다."
  }
}

variable "armor_per_ip_limit_enabled" {
  description = "요청 수 제한 선택. false(기본): 전체 ALL(priority 1600), true: 전체 대신 IP 별(priority 1610). Cloud Armor throttle 은 allow 에서 평가가 끝나 두 한도를 동시에 적용할 수 없음. 로그인 전용 제한(priority 1500)은 두 모드 모두 유지"
  type        = bool
  default     = false
}
