# =============================================================================
# modules/aws/vpn — AWS Site-to-Site VPN ↔ GCP HA VPN (BGP)
# - VGW: 항상 생성 (비용 없음). VPC 에 붙이고 지정한 라우트 테이블에 BGP 경로 전파
# - 고객 게이트웨이·VPN 연결: gcp_interface_ips 를 받은 뒤 생성 (연결부터 시간당 과금)
# - PSK(preshared_keys)는 코드·PR 에 넣지 않음. 버킷 tfvars 로만 전달
# =============================================================================

resource "aws_vpn_gateway" "this" {
  vpc_id          = var.vpc_id
  amazon_side_asn = var.amazon_side_asn

  tags = merge(local.tags, { Name = local.n.vgw })
}

# GCP 에서 BGP 로 받은 경로(PSA·GCP 서브넷)를 라우트 테이블에 자동 반영
# - DB 라우트 테이블: RDS → Cloud SQL(PSA) 응답 경로 (DMS 연속 복제)
resource "aws_vpn_gateway_route_propagation" "this" {
  for_each = var.propagation_route_table_ids

  vpn_gateway_id = aws_vpn_gateway.this.id
  route_table_id = each.value
}

# GCP HA VPN 인터페이스 1개 = 고객 게이트웨이 1개
resource "aws_customer_gateway" "gcp" {
  for_each = local.connections

  bgp_asn    = var.gcp_router_asn
  ip_address = each.value.gcp_ip
  type       = "ipsec.1"

  tags = merge(local.tags, { Name = each.value.cgw_name })
}

resource "aws_vpn_connection" "gcp" {
  for_each = local.connections

  vpn_gateway_id      = aws_vpn_gateway.this.id
  customer_gateway_id = aws_customer_gateway.gcp[each.key].id
  type                = "ipsec.1"
  static_routes_only  = false

  # GCP HA VPN 은 IKEv2 로 맞춤 (GCP 터널 ike_version = 2)
  tunnel1_ike_versions  = ["ikev2"]
  tunnel2_ike_versions  = ["ikev2"]
  tunnel1_inside_cidr   = var.inside_cidrs[each.value.tunnel1_idx]
  tunnel2_inside_cidr   = var.inside_cidrs[each.value.tunnel2_idx]
  tunnel1_preshared_key = var.preshared_keys[each.value.tunnel1_idx]
  tunnel2_preshared_key = var.preshared_keys[each.value.tunnel2_idx]

  tags = merge(local.tags, { Name = each.value.vpn_name })
}
