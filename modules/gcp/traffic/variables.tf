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
