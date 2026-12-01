# Common variables shared identically across all AWS and GCP Terraform roots.
# Any change here must be replicated across every root (verified by `make check-common-vars`).

# 프로젝트 식별자 → modules/naming 의 이름 접두사·project 태그
variable "project" {
  description = "Project identifier"
  type        = string
  default     = "vetcore"
}

# 환경 식별자(prod) → 이름 접두사·env 태그
variable "env" {
  description = "Cloud resource environment identifier (prod by default per naming-convention.md)"
  type        = string
  default     = "prod"
}

# 소유 팀 → team 태그 (비용·책임 추적)
variable "team" {
  description = "Owning team identifier"
  type        = string
  default     = "aws2-core"
}

# 기본 소유자 → owner 태그
variable "owner" {
  description = "Default owner identifier for this root (lowercase)"
  type        = string
  default     = "platform"
}

# 비용 센터 → cost_center 태그 (팀 비용 집계)
variable "cost_center" {
  description = "Cost center identifier"
  type        = string
  default     = "aws-team2-core"
}

# 생성 도구 → managed_by 태그 (수동 생성 리소스와 구분)
variable "managed_by" {
  description = "Provisioning tool identifier"
  type        = string
  default     = "terraform"
}

# lifecycle 태그 값(persistent|test). lifecycle 은 Terraform 예약어라 _tag 를 붙임
variable "lifecycle_tag" {
  description = "Default lifecycle tag value (persistent or test)"
  type        = string
  default     = "persistent"
}
