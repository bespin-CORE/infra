# =============================================================================
# common_variables.tf — 모든 루트·Child Module 공통 변수 (필수 태그 11개의 값)
# - 이 파일은 루트 4개와 Child Module 전체에 바이트 단위로 같은 내용으로 둡니다.
#   한 곳을 고치면 전부 똑같이 복사하세요 (make check-common-vars 가 해시로 검사).
# - 값 기준: 네이밍·태그 규칙 5.1 / AGENTS.md A3
# - cloud·dr_role 기본값은 AWS 기준. GCP 루트는 호출 시 cloud = "gcp", dr_role = "standby" 로 넘깁니다.
# - tier·part 는 리소스·모듈마다 다르므로 모듈 호출 시 넘깁니다 (기본값은 루트 provider 기본 태그용).
# =============================================================================

# 프로젝트 식별자 → 이름 접두사·project 태그
# - 16자 상한: GCP 서비스 계정 ID(<project>-<env>-gke-node)가 30자 제한을 넘지 않게 함 (규칙 2.3)
variable "project" {
  description = "프로젝트 식별자"
  type        = string
  default     = "vetcore"

  validation {
    condition     = length(var.project) <= 16 && can(regex("^[a-z][a-z0-9-]*[a-z0-9]$", var.project))
    error_message = "project 는 16자 이하, 영문 소문자·숫자·하이픈만 쓸 수 있습니다."
  }
}

# 환경 식별자. 클라우드 리소스는 prod 통일 (dev 는 쿠버네티스 네임스페이스·DB 이름에만 사용)
variable "env" {
  description = "인프라 환경 식별자 (클라우드 리소스는 prod 통일)"
  type        = string
  default     = "prod"

  validation {
    condition     = var.env == "prod"
    error_message = "env 는 prod 여야 합니다 (클라우드 리소스는 prod 통일)."
  }
}

variable "cloud" {
  description = "클라우드 서비스 제공자 (aws 또는 gcp)"
  type        = string
  default     = "aws"

  validation {
    condition     = contains(["aws", "gcp"], var.cloud)
    error_message = "cloud 변수는 aws 또는 gcp 여야 합니다."
  }
}

variable "dr_role" {
  description = "재해복구 역할 (primary=AWS, standby=GCP)"
  type        = string
  default     = "primary"

  validation {
    condition     = contains(["primary", "standby"], var.dr_role)
    error_message = "dr_role 변수는 primary 또는 standby 여야 합니다."
  }
}

# team·owner·cost_center: 태그·GCP 라벨 값이므로 소문자·숫자·_·- 만 허용 (규칙 5.1)
# provider default_tags 가 var.* 를 그대로 쓰므로 대문자는 여기서 plan 전에 막음
variable "team" {
  description = "전담 엔지니어링 팀명"
  type        = string
  default     = "devops"

  validation {
    condition     = can(regex("^[a-z][a-z0-9_-]*$", var.team))
    error_message = "team 은 소문자·숫자·_·- 만 쓸 수 있습니다."
  }
}

variable "owner" {
  description = "리소스 관리 책임 주체 (개인 실명 금지)"
  type        = string
  default     = "platform-team"

  validation {
    condition     = can(regex("^[a-z][a-z0-9_-]*$", var.owner))
    error_message = "owner 는 소문자·숫자·_·- 만 쓸 수 있습니다."
  }
}

variable "cost_center" {
  description = "비용 정산 센터 식별자"
  type        = string
  default     = "cc-vetcore-01"

  validation {
    condition     = can(regex("^[a-z][a-z0-9_-]*$", var.cost_center))
    error_message = "cost_center 는 소문자·숫자·_·- 만 쓸 수 있습니다."
  }
}

variable "managed_by" {
  description = "프로비저닝 및 관리 주체 (terraform, argocd, manual)"
  type        = string
  default     = "terraform"

  validation {
    condition     = contains(["terraform", "argocd", "manual"], var.managed_by)
    error_message = "managed_by 변수는 terraform, argocd, manual 중 하나여야 합니다."
  }
}

variable "tier" {
  description = "계층 구분 (web, app, db, cmn). 리소스별 태그"
  type        = string
  default     = "cmn"

  validation {
    condition     = contains(["web", "app", "db", "cmn"], var.tier)
    error_message = "tier 변수는 web, app, db, cmn 중 하나여야 합니다."
  }
}

# lifecycle 은 Terraform 예약어라 변수명은 lifecycle_tag, 태그 키는 lifecycle
variable "lifecycle_tag" {
  description = "리소스 수명주기 태그 (permanent 또는 test)"
  type        = string
  default     = "permanent"

  validation {
    condition     = contains(["permanent", "test"], var.lifecycle_tag)
    error_message = "lifecycle_tag 변수는 permanent 또는 test 여야 합니다."
  }
}

# OpsNow 파트별 비용 집계 기준. network(①) / k8s(②·③) / data(④) / cicd(⑤)
variable "part" {
  description = "OpsNow 파트별 비용 집계 기준 (network, k8s, data, cicd)"
  type        = string
  default     = "network"

  validation {
    condition     = contains(["network", "k8s", "data", "cicd"], var.part)
    error_message = "part 변수는 network, k8s, data, cicd 중 하나여야 합니다."
  }
}
