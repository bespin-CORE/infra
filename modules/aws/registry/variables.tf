# =============================================================================
# modules/aws/registry — 모듈 전용 입력 변수
# - 공통 태그 11개 변수는 common_variables.tf (중복 선언 금지)
# - 모든 변수에 안전한 기본값을 둬서 루트가 값을 넘기지 않아도 plan 이 실패하지 않게 함
# =============================================================================

# [OIDC 공급자] GitHub Actions OIDC 공급자 ARN
# - null(기본): data 소스로 계정에 이미 있는 공급자를 URL 로 조회 (bootstrap/aws 가 만든 계정당 1개 공급자)
# - 값 지정: 조회를 건너뛰고 이 ARN 을 그대로 씀 (공급자를 다른 경로로 관리하는 경우 대비)
# - 왜 terraform_remote_state 를 안 쓰나: bootstrap state 읽기 권한·경로에 묶이지 않게 하기 위함
variable "github_oidc_provider_arn" {
  description = "GitHub Actions OIDC 공급자 ARN (null 이면 URL 로 조회)"
  type        = string
  default     = null
}

# [신뢰 대상] 이미지를 push 할 수 있는 GitHub 조직·레포·브랜치
# - 조합 결과: repo:<github_org>/<app_repo_name>:ref:refs/heads/<allowed_branch>
# - 왜 main 하나만: PR·포크·임의 브랜치에서 운영 레지스트리로 이미지를 올리지 못하게 하기 위함
variable "github_org" {
  description = "OIDC 신뢰 대상 GitHub 조직 이름"
  type        = string
  default     = "bespin-CORE"
}

variable "app_repo_name" {
  description = "이미지를 빌드·push 하는 GitHub 앱 레포 이름"
  type        = string
  default     = "app"
}

variable "allowed_branch" {
  description = "ECR push 를 허용할 브랜치 이름 (refs/heads/ 뒤 부분)"
  type        = string
  default     = "main"
}

# [수명주기 정책] 태그 이미지 보관 개수
# - 정수만 허용: ECR 수명주기 countNumber 는 정수라서 1.5 같은 값은 apply 때 AWS 가 거부함 → plan 전에 막음
# - 무엇: 태그가 붙은 이미지는 최신 N개만 남기고 오래된 것부터 만료
# - 왜 20: main 머지마다 새 태그(커밋 SHA)가 쌓이므로, 롤백에 충분한 이력만 두고 저장 비용을 제한
variable "keep_tagged_images" {
  description = "레포별로 보관할 태그 이미지 최대 개수"
  type        = number
  default     = 20

  validation {
    condition     = var.keep_tagged_images >= 1 && floor(var.keep_tagged_images) == var.keep_tagged_images
    error_message = "keep_tagged_images 는 1 이상의 정수여야 합니다."
  }
}

# [수명주기 정책] 태그 없는 이미지 보관 일수
# - 무엇: 빌드 중간 산출물·덮어써진 이미지(태그 없음)를 N일 뒤 삭제
# - 왜 7일: 실패한 배포 조사에 쓸 여유를 두면서 쓰레기 이미지가 계속 쌓이지 않게 함
variable "untagged_expire_days" {
  description = "태그 없는 이미지를 지우기까지의 일수"
  type        = number
  default     = 7

  validation {
    condition     = var.untagged_expire_days >= 1 && floor(var.untagged_expire_days) == var.untagged_expire_days
    error_message = "untagged_expire_days 는 1 이상의 정수여야 합니다."
  }
}
