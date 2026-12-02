# =============================================================================
# bootstrap/aws — 이 루트 전용 입력 변수
# - 공통 태그용 변수(project·env 등 11개)는 common_variables.tf 에 있음 (해시 동일 유지 파일)
# - 실제 값은 terraform.tfvars(커밋 금지)로 넘기며, 형식은 terraform.tfvars.example 참고
# =============================================================================

# 리소스를 만들 리전. backend.tf 의 region 과 같아야 state 버킷 위치가 맞음
variable "aws_region" {
  description = "AWS 리전 (state 버킷·KMS·IAM 리소스 생성 위치)"
  type        = string
  default     = "ap-northeast-2"
}

# state 버킷 이름 뒤에 붙일 추가 접미사
# - 기본값 "": modules/naming 의 tfstate_s3 이름을 그대로 사용
# - S3 버킷 이름은 전 세계에서 유일해야 하므로, 이름이 이미 쓰이고 있을 때만 값을 넣음
# - 기본값을 비워 둔 이유: 개인 연습 계정·팀 계정 등 어느 계정에서도 코드 수정 없이 재사용하기 위함
variable "state_bucket_suffix" {
  description = "state 버킷 이름 충돌 시 뒤에 붙일 접미사 (비우면 naming 모듈 이름 그대로)"
  type        = string
  default     = ""
}

# OIDC 신뢰 정책에서 허용할 GitHub 조직 (CI plan 역할을 맡을 수 있는 레포의 소유자)
variable "github_org" {
  description = "OIDC 신뢰 대상 GitHub 조직 이름"
  type        = string
  default     = "bespin-CORE"
}

# 읽기 전용 plan 을 허용할 인프라 레포 이름 (github_org/infra_repo_name 조합만 역할 위임 가능)
variable "infra_repo_name" {
  description = "읽기 전용 plan 을 실행할 GitHub 인프라 레포 이름"
  type        = string
  default     = "infra"
}

# GitHub Actions OIDC 공급자 TLS 인증서 지문
# - AWS 는 현재 GitHub OIDC 를 신뢰 CA 로 직접 검증하지만, API 가 값을 요구하므로 공개 지문 2개를 넣어 둠
# - GitHub 가 인증서를 바꿔 지문이 공지되면 이 목록만 고쳐 재적용
variable "github_oidc_thumbprints" {
  description = "GitHub Actions OIDC 공급자 TLS 인증서 지문 목록"
  type        = list(string)
  default     = ["6938fd4d98bab03faadb97b34396831e3780aea1", "1c58a3a8518e8759bf075b76b750d4f2df264fcd"]
}

# tfstate 버킷 수명주기 보관 일수 (현재 버전은 절대 만료하지 않고 이전 버전만 정리)
variable "tfstate_noncurrent_retention_days" {
  description = "tfstate 버킷 이전 버전 및 .tflock 잔여 버전 보관 일수"
  type        = number
  default     = 90
}

variable "abort_incomplete_multipart_days" {
  description = "미완료 멀티파트 업로드 자동 정리 일수"
  type        = number
  default     = 7
}
