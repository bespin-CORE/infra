# =============================================================================
# bootstrap/gcp — 이 루트 전용 입력 변수
# - 공통 라벨용 변수(project·env 등 11개)는 common_variables.tf 에 있음 (해시 동일 유지 파일)
# - 실제 값은 terraform.tfvars(커밋 금지)로 넘기며, 형식은 terraform.tfvars.example 참고
# =============================================================================

# 리소스를 만들 GCP 프로젝트 ID
# - 기본값을 두지 않은 이유: 실제 프로젝트 ID 를 public 레포 코드에 남기지 않기 위함
#   (값은 state 버킷의 2단 tfvars 로만 주입)
variable "gcp_project_id" {
  description = "GCP 프로젝트 ID (API 활성화·state 버킷·WIF·서비스 계정 생성 대상)"
  type        = string
}

# 리소스를 만들 리전. state 버킷도 이 리전 단일 위치(regional)로 생성됨
variable "gcp_region" {
  description = "GCP 리전 (state 버킷 위치 및 provider 기본 리전)"
  type        = string
  default     = "asia-northeast3"
}

# state 버킷 이름 뒤에 붙일 추가 접미사
# - 기본값 "": modules/naming 의 tfstate_gcs 이름(이미 팀 접미사 포함)을 그대로 사용
# - GCS 버킷 이름은 전 세계에서 유일해야 하므로, 이름이 이미 쓰이고 있을 때만 값을 넣음
# - 기본값을 비워 둔 이유: 개인 연습 프로젝트·팀 프로젝트 어디서든 코드 수정 없이 재사용하기 위함
variable "state_bucket_suffix" {
  description = "state 버킷 이름 충돌 시 뒤에 붙일 접미사 (비우면 naming 모듈 이름 그대로)"
  type        = string
  default     = ""
}

# SA 바인딩(principalSet .../attribute.repository/<org>/<repo>)에서 허용할 GitHub 조직 이름
variable "github_org" {
  description = "WIF 신뢰 대상 GitHub 조직 이름"
  type        = string
  default     = "bespin-CORE"
}

# WIF provider attribute_condition 에서 허용할 GitHub 조직의 "불변 숫자 ID"
# - 왜 이름(github_org) 대신 ID 로 거는가: 조직 이름은 변경 가능하고, 바뀐 뒤 옛 이름을 다른 사람이
#   등록할 수 있음. 이름 조건이면 그 조직 토큰도 Pool 에 들어오지만 숫자 ID 는 절대 재사용되지 않음
# - 기본값 327725381 = bespin-CORE (`gh api orgs/bespin-CORE --jq .id` 로 확인)
# - 조직을 옮기면 위 명령으로 새 ID 를 확인해 2단 tfvars 에 넣음
# - github_org(이름)는 SA 바인딩의 attribute.repository(<org>/<repo>) 값에 계속 쓰임
variable "github_org_id" {
  description = "WIF 신뢰 대상 GitHub 조직의 불변 숫자 ID (assertion.repository_owner_id)"
  type        = string
  default     = "327725381"
}

# 읽기 전용 plan SA 를 쓸 수 있는 인프라 레포 이름 (github_org/infra_repo_name 조합만 위임 가능)
variable "infra_repo_name" {
  description = "읽기 전용 plan 을 실행할 GitHub 인프라 레포 이름"
  type        = string
  default     = "infra"
}

# tfstate 버킷 수명주기: 이전(ARCHIVED) 버전 보관 일수 (현재 버전은 절대 삭제하지 않음)
variable "tfstate_noncurrent_retention_days" {
  description = "tfstate 버킷 이전(ARCHIVED) 버전 보관 일수"
  type        = number
  default     = 90
}

# tfstate 버킷 수명주기: 끝나지 않은 멀티파트(XML API) 업로드 자동 정리 일수
variable "abort_incomplete_multipart_days" {
  description = "미완료 멀티파트 업로드 자동 정리 일수"
  type        = number
  default     = 7
}
