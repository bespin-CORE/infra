# =============================================================================
# modules/aws/registry/locals.tf — 이름·태그·신뢰 조건의 단일 소스
# =============================================================================

# [네이밍 모듈] 이름은 modules/naming 에서 직접 받음 (modules/aws/iam·cache 와 같은 방식)
# - ECR 레포 이름(vetcore/web·vetcore/was)과 ci_push 역할 이름을 팀 규칙과 일치시키기 위함
module "naming" {
  source = "../../naming"

  project       = var.project
  env           = var.env
  cloud         = var.cloud
  dr_role       = var.dr_role
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = var.tier
  lifecycle_tag = var.lifecycle_tag
  part          = var.part
}

locals {
  # ECR 레포 2개. 키(web·was)는 for_each 키이자 출력 맵의 키
  repositories = {
    web = module.naming.names.ecr_web # vetcore/web (프론트엔드 이미지)
    was = module.naming.names.ecr_was # vetcore/was (백엔드 API 이미지)
  }

  ci_push_role_name = module.naming.names.ci_push_role

  # OIDC 공급자 ARN: 변수로 받았으면 그대로, 아니면 data 소스 조회 결과
  github_oidc_provider_arn = var.github_oidc_provider_arn != null ? var.github_oidc_provider_arn : data.aws_iam_openid_connect_provider.github[0].arn

  # OIDC 토큰 sub 허용 값
  # - 일반 형식: repo:<org>/<repo>:ref:refs/heads/<branch>
  # - 불변(immutable) subject 를 켠 레포 형식: repo:<org>@<id>/<repo>@<id>:ref:... (bootstrap/aws ci_plan 과 동일하게 허용)
  allowed_subjects = [
    "repo:${var.github_org}/${var.app_repo_name}:ref:refs/heads/${var.allowed_branch}",
    "repo:${var.github_org}@*/${var.app_repo_name}@*:ref:refs/heads/${var.allowed_branch}",
  ]

  # 11개 공통 태그 (common_variables.tf). 루트에서 tier = "cmn", part = "cicd" 로 전달
  # - 왜 직접 붙이나: tflint aws_resource_missing_tags 는 모듈 단독 검사에서 루트 default_tags 를 보지 못함
  tags = {
    project     = var.project
    env         = var.env
    cloud       = var.cloud
    dr_role     = var.dr_role
    team        = var.team
    owner       = var.owner
    cost_center = var.cost_center
    managed_by  = var.managed_by
    tier        = var.tier
    lifecycle   = var.lifecycle_tag
    part        = var.part
  }
}
