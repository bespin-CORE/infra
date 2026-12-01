# =============================================================================
# envs/aws-prod — AWS 주 사이트 루트 (1단계: 스켈레톤)
# - 1단계 범위: modules/naming 호출만 포함 → 실제로 만들어지는 AWS 리소스는 0개
#   (plan 결과: 0 to add, 0 to change, 0 to destroy)
# - 왜 스켈레톤부터: backend·provider·버전 고정·공통 변수·CI(validate·tflint·plan) 경로를
#   리소스 없이 먼저 검증해 두고, 이후 모듈을 하나씩 PR 로 추가해 리뷰 범위를 작게 유지하기 위함
# - 다음 단계: modules/aws/<영역> 모듈을 아래에 module 블록으로 하나씩 추가
#   (예: vpc → iam → registry → db·cache → edge·traffic, 순서는 README 로드맵 참고)
#   새 모듈은 이름·태그를 module.naming.names / module.naming.tier_tags 로 받음
# - 주의: 아직 존재하지 않는 클러스터·리소스를 조회하는 data 소스는 넣지 않음
#   (해당 리소스가 생기기 전 plan 이 실패하므로 관련 모듈 단계에서 함께 추가)
# =============================================================================

# [네이밍·태그 모듈] 모든 리소스 이름과 공통 태그의 단일 소스
# - project·env·team·owner·cost_center·managed_by·lifecycle_tag: common_variables.tf 값을 그대로 전달
# - cloud = "aws", dr_role = "primary": 이 루트는 AWS 주 사이트이므로 고정값
# - 출력 default_tags 는 providers.tf 의 default_tags 로 바로 사용됨
module "naming" {
  source = "../../modules/naming"

  project       = var.project
  cloud         = "aws"
  env           = var.env
  dr_role       = "primary"
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  lifecycle_tag = var.lifecycle_tag
}
