# =============================================================================
# modules/gcp/iam/locals.tf — 내부 계산 값 (이름, ESO 시크릿 조건식)
# =============================================================================

# [네이밍 모듈] 이름의 단일 소스 (modules/gcp/vpc 와 같은 방식: 모듈 안에서 직접 호출)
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
  n = module.naming.names

  # ESO 가 읽을 수 있는 시크릿 ID (기본: DB 앱 계정·메일·Slack Webhook 3개. Valkey 는 GCP 에 없음)
  eso_secret_ids = coalesce(var.eso_secret_ids, [
    local.n.gcp_secret_db_app,         # vetcore-prod-db-app
    local.n.gcp_secret_mail,           # vetcore-prod-mail
    "${var.project}-${var.env}-slack", # vetcore-prod-slack
  ])

  # 시크릿별 바인딩 대신 프로젝트 바인딩 + IAM 조건으로 범위를 좁힘
  # - 시크릿이 아직 없어도 apply 가능 (시크릿 생성 주체·시점과 분리)
  # - 시크릿 버전 리소스 이름: projects/<번호>/secrets/<ID>/versions/<버전> → "/" 까지 비교해 접두사가 같은 다른 시크릿 차단
  eso_secret_condition = join(" || ", [
    for id in local.eso_secret_ids :
    "resource.name.startsWith(\"projects/${data.google_project.this.number}/secrets/${id}/\")"
  ])
}
