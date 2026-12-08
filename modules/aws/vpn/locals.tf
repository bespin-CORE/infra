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

  # 필수 11개 전부 직접 지정 (modules/aws/vpc README "태그"와 같은 방식)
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

  # 2단계 apply: GCP HA VPN 인터페이스 IP 를 받은 뒤에만 고객 게이트웨이·VPN 연결을 만듦
  #   VGW 는 항상 만듦 (비용 없음, VPC 에 붙여 두고 라우트 전파 준비)
  connections_enabled = length(var.gcp_interface_ips) > 0

  # 연결 a ↔ GCP HA VPN 인터페이스 0, 연결 b ↔ 인터페이스 1 (GCP 공식 HA VPN↔AWS 구성)
  # - 연결마다 터널 2개 → inside_cidrs 순서 [a1, a2, b1, b2]
  connection_keys = slice(["a", "b"], 0, var.connection_count)

  connections = local.connections_enabled ? {
    for i, k in local.connection_keys : k => {
      index       = i
      gcp_ip      = var.gcp_interface_ips[i]
      cgw_name    = "${local.n.cgw_gcp_base}-${k}"
      vpn_name    = "${local.n.vpn_gcp}-${k}"
      tunnel1_idx = i * 2
      tunnel2_idx = i * 2 + 1
    }
  } : {}
}
