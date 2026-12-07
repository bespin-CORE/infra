# =============================================================================
# envs/gcp-prod — 이 루트 전용 입력 변수
# - 공통 라벨 변수 11개는 common_variables.tf (해시 동일 유지 파일) 에 있음
# - 실제 값은 state 버킷의 2단 tfvars(tfvars/gcp-prod/terraform.tfvars)에만 둠
# =============================================================================

# 대상 GCP 프로젝트 ID (필수, 기본값 없음) — public 레포라 코드·PR 에 실제 값을 적지 않음
variable "gcp_project_id" {
  description = "대상 GCP 프로젝트 ID"
  type        = string
}

# 리소스 배포 리전 (서울). bootstrap/gcp 와 같은 값을 써야 state 버킷·리소스 리전이 일치
variable "gcp_region" {
  description = "GCP 리전"
  type        = string
  default     = "asia-northeast3"
}

# [2-Phase] 클러스터(GKE) 의존 리소스 생성 여부
# - PHASE=1 (false): 클러스터 전 기반 리소스만 / PHASE=2 (true): GKE 생성·NEG 연결 단계
# - Makefile `make plan-gcp PHASE=1|2` 가 -var=enable_cluster_resources=... 로 넘기므로
#   변수가 없으면 plan 이 "undeclared variable" 로 실패함 → 모듈이 없어도 미리 선언
# - 기본값 false: 변수 파일에 값이 없을 때 클러스터 의존 리소스를 만들지 않는 안전한 쪽
variable "enable_cluster_resources" {
  description = "GKE 클러스터 의존 리소스 생성 여부 (PHASE=1: false, PHASE=2: true)"
  type        = bool
  default     = false
}
