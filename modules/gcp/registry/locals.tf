# =============================================================================
# modules/gcp/registry — 네이밍 모듈 호출·라벨 계산
# =============================================================================

# [네이밍 모듈] 레포지토리 이름(gcp_ar_repo)·SA ID(gcp_sa_ci_push)·라벨의 단일 소스
# - cloud·dr_role 을 조건식으로 넘기는 이유: GCP 모듈이라 결과는 항상 "gcp"·"standby" 로 고정하되,
#   common_variables.tf 는 해시 동일 유지 파일이라 tflint-ignore 주석을 달 수 없으므로
#   변수를 참조해 tflint terraform_unused_declarations 경고를 피함 (bootstrap/gcp·envs/gcp-prod 와 같은 패턴)
module "naming" {
  source = "../../naming"

  project       = var.project
  cloud         = var.cloud == "gcp" ? var.cloud : "gcp"
  env           = var.env
  dr_role       = var.dr_role == "standby" ? var.dr_role : "standby"
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = var.tier
  lifecycle_tag = var.lifecycle_tag
  part          = var.part
}

locals {
  # 리소스 라벨 (envs/gcp-prod README "리소스 라벨 규칙", PR #40)
  # - 공통 라벨은 루트 provider default_labels 가 붙이고, 여기서는 tier·lifecycle + 모듈 part 를 붙임
  # - part 를 명시하는 이유: 루트 default_labels 의 part 는 "network" 라, 덮어쓰지 않으면
  #   레지스트리 저장 비용이 cicd 가 아닌 network 로 OpsNow 에 집계됨 (같은 키는 리소스 라벨 우선)
  # - tier_tags 키는 "cmn" 고정: 레지스트리는 앱·DB 어느 계층에도 속하지 않는 공통 자원 (envs/gcp-prod 모듈 표)
  labels = merge(module.naming.tier_tags["cmn"], { part = var.part })
}
