# ---------------------------------------------------------------------------
# 위치·네트워크 (envs/gcp-prod 에서는 module.vpc 출력으로 전달)
# ---------------------------------------------------------------------------
variable "region" {
  description = "Cloud SQL·DMS 리전"
  type        = string
  default     = "asia-northeast3"
}

variable "network_id" {
  description = "Cloud SQL 사설 IP·DMS VPC 피어링에 쓸 VPC ID (projects/<p>/global/networks/<name>)"
  type        = string
}

variable "psa_connection_id" {
  description = "PSA 비공개 서비스 연결 ID (module.vpc.psa_connection_id). Cloud SQL 이 연결 이후 생성되도록 순서를 넘기는 용도"
  type        = string
}

# ---------------------------------------------------------------------------
# Cloud SQL (docs/DB 규칙.md 1·7장)
# ---------------------------------------------------------------------------
# 승격한 인스턴스는 DMS 대상으로 다시 못 쓰고(빈 인스턴스만 가능), 지운 이름은 약 1주일 재사용 불가
# → DMS 재구성 때 승격된 인스턴스를 state 에서 분리(보관)하고 접미사를 바꿔 새로 만듦 (README "DMS 재구성")
variable "cloudsql_name_suffix" {
  description = "Cloud SQL 인스턴스 이름 접미사 (예: -r2). 빈 값이면 naming 기본 이름"
  type        = string
  default     = ""

  validation {
    condition     = can(regex("^(-[a-z0-9]+)?$", var.cloudsql_name_suffix))
    error_message = "cloudsql_name_suffix 는 빈 값이거나 -로 시작하는 소문자·숫자여야 합니다 (예: -r2)."
  }
}

variable "cloudsql_tier" {
  description = "Cloud SQL 머신 타입. 사양 변경은 재시작이므로 성능 테스트로 확정해 DMS 시작 전에 반영"
  type        = string
  default     = "db-custom-1-3840"
}

variable "cloudsql_disk_size_gb" {
  description = "초기 디스크 크기 (GiB). 자동 확장이 켜져 있어 이후 값은 무시함"
  type        = number
  default     = 20
}

variable "deletion_protection" {
  description = "삭제 보호 (Terraform + GCP API 양쪽). 팀 규칙상 true. 지울 때만 false 로 바꾸는 PR"
  type        = bool
  default     = true
}

variable "backup_enabled" {
  description = "자동 백업 + PITR(binlog). 복제본 동안은 false(백업 설정을 관리하지 않음, DMS 가 바꿈), 승격 직후 true 로 바꿔 apply (DB 규칙 7장 GCP 운영 중 백업)"
  type        = bool
  default     = false
}

variable "backup_retention_days" {
  description = "자동 백업·PITR 보존 일수 (backup_enabled = true 일 때)"
  type        = number
  default     = 7
}

# ---------------------------------------------------------------------------
# DMS 연속 복제 (docs/DB 규칙.md 8장, agent_infra A7 [5]단계)
# ---------------------------------------------------------------------------
variable "enable_dms" {
  description = "DMS 연결 프로필·이전 작업 생성. VPN·RDS 복제 계정 준비 후 true"
  type        = bool
  default     = false
}

variable "rds_source_host" {
  description = "RDS 엔드포인트 또는 사설 IP (VPN 경로로 닿아야 함). AWS state 를 읽지 않고 tfvars 로 받음"
  type        = string
  default     = ""

  validation {
    condition     = !var.enable_dms || var.rds_source_host != ""
    error_message = "enable_dms = true 이면 rds_source_host 가 필요합니다."
  }
}

variable "rds_source_port" {
  description = "RDS 포트"
  type        = number
  default     = 3306
}

variable "dms_source_username" {
  description = "RDS 복제 전용 계정 (관리 EC2 에서 사람이 만듦, 앱 계정과 분리)"
  type        = string
  default     = "vetcore_repl"
}

variable "migration_job_desired_state" {
  description = "이전 작업 상태. 만들 때는 NOT_STARTED, 검증 후 RUNNING 으로 바꿔 시작"
  type        = string
  default     = "NOT_STARTED"

  validation {
    condition     = contains(["NOT_STARTED", "RUNNING"], var.migration_job_desired_state)
    error_message = "migration_job_desired_state 는 NOT_STARTED 또는 RUNNING 이어야 합니다."
  }
}

# Cloud Monitoring 알림 채널 (monitoring.tf). 비우면 복제 지연 알림 정책 미생성
variable "critical_notification_channels" {
  description = "DMS 복제 지연(Critical) 알림 채널 ID 목록 (projects/<id>/notificationChannels/<번호>)"
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for c in var.critical_notification_channels : can(regex("^projects/[^/]+/notificationChannels/[0-9]+$", c))])
    error_message = "critical_notification_channels 는 projects/<project>/notificationChannels/<번호> 형식이어야 합니다."
  }
}

variable "replication_lag_threshold_sec" {
  description = "복제 지연 알림 기준(초). 이 값을 300초 넘게 초과하면 알림"
  type        = number
  default     = 60
}
