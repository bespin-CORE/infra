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

  # 리소스 라벨 규칙은 modules/gcp/vpc 와 같음 (tier·lifecycle + 모듈 part)
  labels = merge(module.naming.tier_tags[var.tier], { part = var.part })

  # 2단계 apply: AWS 쪽 VPN 연결이 생겨 aws_tunnels 를 받은 뒤에만 터널·BGP 를 만듦
  #   1단계(aws_tunnels = []): HA VPN 게이트웨이 + Cloud Router 만 → 인터페이스 IP 2개를 AWS 로 넘김
  #   2단계(aws_tunnels 4개 또는 2개): 외부 VPN 게이트웨이 + 터널 + 라우터 인터페이스·BGP 피어
  tunnels_enabled = length(var.aws_tunnels) > 0

  # 터널 k ↔ HA VPN 인터페이스 매핑 (GCP 공식 HA VPN↔AWS 구성)
  #   AWS 연결 a = 고객 게이트웨이 IP = HA VPN 인터페이스 0 → 터널 0·1
  #   AWS 연결 b = 고객 게이트웨이 IP = HA VPN 인터페이스 1 → 터널 2·3
  #   2터널(연결 1개)이면 터널 0·1 모두 인터페이스 0
  tunnels = {
    for idx, t in var.aws_tunnels : tostring(idx) => {
      index            = idx
      name             = "${local.n.gcp_vpn_tunnel_base}-${idx}"
      ha_vpn_interface = floor(idx / 2)
      peer_interface   = idx
      aws_outside_ip   = t.outside_ip
      router_ip_range  = "${t.cgw_inside_ip}/30"
      bgp_peer_ip      = t.vgw_inside_ip
      router_interface = "${local.n.gcp_vpn_tunnel_base}-${idx}-if"
      router_peer      = "${local.n.gcp_vpn_tunnel_base}-${idx}-bgp"
    }
  }

  # 외부 VPN 게이트웨이 이중화 유형: AWS 연결 2개(터널 4) → FOUR_IPS, 연결 1개(터널 2) → TWO_IPS
  # 바꾸면 외부 게이트웨이가 교체되고 터널도 다시 만들어짐 (터널 수는 처음부터 정해서 시작)
  peer_redundancy_type = length(var.aws_tunnels) == 4 ? "FOUR_IPS_REDUNDANCY" : "TWO_IPS_REDUNDANCY"
}
