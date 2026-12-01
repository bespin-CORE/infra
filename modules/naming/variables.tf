# =============================================================================
# modules/naming — 입력 변수
# - 루트의 common_variables.tf 값(project·env·team·owner·cost_center·managed_by·lifecycle_tag)과
#   루트별 고정값(cloud·dr_role)을 받아 이름·태그를 계산
# - validation 블록: 오타·대문자 값이 이름·태그로 퍼지기 전에 plan 단계에서 차단
# =============================================================================

# 프로젝트 식별자. 모든 이름 접두사의 첫 토큰이 됨
# - validation: S3 버킷·GCP 리소스 이름 규칙(RFC 1123, 소문자·숫자·하이픈)을 미리 강제해 apply 실패를 막음
variable "project" {
  description = "Project identifier (lowercase, RFC 1123)"
  type        = string
  default     = "vetcore"

  validation {
    # [인수인계] 16자 상한: GCP SA ID(<project>-<env>-gke-node)가 30자 제한을 넘지 않도록 보장 (네이밍 규칙 수정본 2.3)
    condition     = length(var.project) <= 16 && can(regex("^[a-z][a-z0-9-]*[a-z0-9]$", var.project))
    error_message = "project must be at most 16 chars and use lowercase letters, numbers, and hyphens only."
  }
}

# 클라우드 구분(aws|gcp). 기본값 없음 → 호출하는 루트가 반드시 명시 (잘못된 클라우드 이름 방지)
variable "cloud" {
  description = "Cloud provider identifier (aws or gcp)"
  type        = string

  validation {
    condition     = contains(["aws", "gcp"], var.cloud)
    error_message = "cloud must be either 'aws' or 'gcp'."
  }
}

# 환경 구분(prod|dev). 이름 접두사와 env 태그에 사용
variable "env" {
  description = "Environment identifier (prod or dev)"
  type        = string
  default     = "prod"

  validation {
    condition     = contains(["prod", "dev"], var.env)
    error_message = "env must be either 'prod' or 'dev'."
  }
}

# DR 역할(primary=AWS 주 사이트, standby=GCP 대기 사이트). 기본값 없음 → 루트가 명시
# - 왜: 장애 전환 시 어느 쪽 리소스인지 태그만으로 구분하기 위함
variable "dr_role" {
  description = "DR role for tagging/labeling (primary or standby)"
  type        = string

  validation {
    condition     = contains(["primary", "standby"], var.dr_role)
    error_message = "dr_role must be either 'primary' or 'standby'."
  }
}

# 소유 팀 태그 (비용·책임 추적용)
variable "team" {
  description = "Owning team identifier"
  type        = string
  default     = "aws2-core"
}

# 기본 소유자 태그. 기본값 없음 → 루트의 common_variables.tf 값(owner)을 넘겨받음
variable "owner" {
  description = "Default owner identifier (lowercase alphanumeric/hyphen)"
  type        = string
}

# 비용 센터 태그 (Cost Explorer·Billing 에서 팀 비용 집계용)
variable "cost_center" {
  description = "Cost center identifier"
  type        = string
  default     = "aws-team2-core"
}

# 생성 도구 태그. 콘솔 수동 생성(manual)·Argo CD 생성 리소스와 Terraform 관리 리소스를 구분
variable "managed_by" {
  description = "Provisioning tool identifier"
  type        = string
  default     = "terraform"

  validation {
    condition     = contains(["terraform", "argocd", "manual"], var.managed_by)
    error_message = "managed_by must be one of terraform, argocd, manual."
  }
}

# lifecycle 태그 값(permanent=유지, test=정리 대상)
# - 변수명이 lifecycle_tag 인 이유: lifecycle 은 Terraform 예약어라 변수명으로 쓸 수 없음
# - [인수인계] 기본값을 네이밍 규칙 수정본 5.1 공식값 "permanent" 로 변경.
#   기존 tfvars 의 "persistent" 는 하위 호환을 위해 계속 허용 (점진 전환 후 제거 예정)
variable "lifecycle_tag" {
  description = "Lifecycle tag value (permanent, persistent(legacy), or test). Named lifecycle_tag to avoid reserved keyword conflict."
  type        = string
  default     = "permanent"

  validation {
    condition     = contains(["permanent", "persistent", "test"], var.lifecycle_tag)
    error_message = "lifecycle_tag must be one of 'permanent', 'persistent', or 'test'."
  }
}
