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

  # 리소스 라벨 (envs/gcp-prod README 4절 "리소스 라벨 규칙")
  # - 공통 8개는 루트 provider default_labels 가 붙이고, 여기서는 tier·lifecycle + 모듈 part 를 붙임
  # - part 를 명시하는 이유: provider default_labels 의 part 는 루트 기본값이라
  #   모듈 값이 비용 집계에 반영되려면 리소스 라벨로 덮어써야 함 (같은 키는 리소스 라벨 우선)
  labels = merge(module.naming.tier_tags[var.tier], { part = var.part })

  # 부트 디스크 라벨(boot_disk.initialize_params.labels)은 리소스 최상위 labels 가 아니라
  # provider default_labels 가 붙지 않음 → 공통 라벨까지 넣어 11개를 채움
  disk_labels = merge(module.naming.default_labels, local.labels)

  # PSA 예약 대역은 DB 용도 → tier 만 db 로 덮어씀
  psa_labels = merge(local.labels, { tier = "db" })

  # GCP LB·헬스체크 프로버 대역 (Google 고정값, 외부 Application LB·NEG 헬스체크)
  # https://cloud.google.com/load-balancing/docs/health-check-concepts#ip-ranges
  lb_health_check_ranges = ["35.191.0.0/16", "130.211.0.0/22"]

  # IAP TCP 포워딩 대역 (Google 고정값). SSH 인바운드는 이 대역만 허용 (AGENTS.md A8)
  iap_tcp_forwarding_range = "35.235.240.0/20"

  # 관리 VM 에 붙는 네트워크 태그 → IAP SSH 방화벽 대상
  mgmt_network_tag = "iap-ssh"

  # PSA 예약 대역 "10.30.0.0/20" → 주소·접두사 길이로 분리
  psa_address       = cidrhost(var.psa_cidr, 0)
  psa_prefix_length = tonumber(split("/", var.psa_cidr)[1])

  # 관리 VM 존: 미지정 시 gcp_region 의 "-a" 존 → 리전을 바꿔도 관리 서브넷과 같은 리전에 생성
  mgmt_vm_zone = coalesce(var.mgmt_vm_zone, "${var.gcp_region}-a")
}
