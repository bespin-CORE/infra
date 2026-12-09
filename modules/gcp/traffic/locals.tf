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

  # SAN 접두사는 정렬·중복 제거해서 사용
  # - 인증서 managed.domains 는 바꿀 수 없는 값이라, 목록 순서만 바뀌어도 인증서가 교체됨
  #   (고정 이름이라 삭제 → 생성 순서가 되고, Map Entry 가 옛 인증서를 참조 중이면 삭제가 거부되어 apply 실패)
  # - 정렬해 두면 san_prefixes 순서를 바꿔도 plan 변경 없음
  san_prefixes_sorted = sort(distinct(var.san_prefixes))

  # 인증서 대상 도메인 목록 (기본 도메인 먼저 + 정렬된 SAN)
  cert_domains = concat(
    [var.domain_name],
    [for prefix in local.san_prefixes_sorted : "${prefix}.${var.domain_name}"]
  )

  # 인덱스가 아니라 이름 키(기본 도메인 = "apex", SAN = 접두사)로 DNS 인증·Map Entry 를 만듦
  # - 접두사를 추가·삭제해도 다른 도메인의 리소스 키가 밀리지 않음
  cert_domain_map = merge(
    { apex = var.domain_name },
    { for prefix in local.san_prefixes_sorted : prefix => "${prefix}.${var.domain_name}" }
  )

  # DNS 인증·Map Entry 리소스 이름 (키를 끝에 붙임)
  # - 이름 길이는 project 길이 + 접두사 길이로 정해지므로 main.tf precondition 에서 63자 이하인지 확인
  cert_dnsauth_names   = { for key, domain in local.cert_domain_map : key => "${local.n.gcp_cert_dnsauth}-${key}" }
  cert_map_entry_names = { for key, domain in local.cert_domain_map : key => "${local.n.gcp_cert_map}-${key}" }
  cert_name_max_length = 63
}
