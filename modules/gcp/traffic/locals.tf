# =============================================================================
# modules/gcp/traffic/locals.tf — 이름, 라벨, 인증서 도메인 매핑
# =============================================================================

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

  # 리소스 라벨 (지원되는 리소스에만 부착)
  labels = merge(module.naming.tier_tags[var.tier], { part = var.part })

  # 인증서 대상 도메인 목록 (기본 도메인 + SAN 접두사)
  cert_domains = distinct(concat(
    [var.domain_name],
    [for prefix in var.san_prefixes : "${prefix}.${var.domain_name}"]
  ))

  # 인덱스 기반 키로 Certificate Manager 리소스 이름 길이(63자)·문자 규칙 보장
  cert_domain_map = {
    for idx, domain in local.cert_domains : tostring(idx) => domain
  }
}
