# =============================================================================
# modules/gcp/vpn — GCP HA VPN ↔ AWS Site-to-Site VPN (BGP)
# - 1단계: HA VPN 게이트웨이 + Cloud Router (비용 없음) → 인터페이스 IP 2개를 AWS 로 넘김
# - 2단계: aws_tunnels 를 받으면 외부 VPN 게이트웨이·터널·BGP 생성 (터널부터 과금)
# - PSK(shared_secrets)는 코드·PR 에 넣지 않음. 버킷 tfvars 로만 전달
# =============================================================================

# HA VPN 게이트웨이: 공인 IP 인터페이스 2개 (0·1). AWS 고객 게이트웨이 IP 로 씀
resource "google_compute_ha_vpn_gateway" "this" {
  name    = local.n.gcp_havpn
  region  = var.gcp_region
  network = var.network_id
  labels  = local.labels
}

# VPN 전용 Cloud Router (NAT 라우터와 분리 — modules/gcp/vpc 의 router-nat)
# - 광고: 리전 서브넷 전체 + PSA 대역(Cloud SQL). PSA 는 피어링 대역이라 ALL_SUBNETS 에 안 들어감
#   → AWS 가 Cloud SQL(DMS 대상)로 돌아오는 경로를 알려면 커스텀 광고가 꼭 필요
resource "google_compute_router" "this" {
  name        = local.n.gcp_vpn_router
  description = "HA VPN BGP router to AWS"
  region      = var.gcp_region
  network     = var.network_id

  bgp {
    asn               = var.gcp_router_asn
    advertise_mode    = "CUSTOM"
    advertised_groups = ["ALL_SUBNETS"]

    dynamic "advertised_ip_ranges" {
      for_each = var.extra_advertised_ranges
      content {
        range       = advertised_ip_ranges.value.range
        description = advertised_ip_ranges.value.description
      }
    }
  }
}

# AWS 터널 외부 IP 를 담는 외부 VPN 게이트웨이 (인터페이스 순서 = aws_tunnels 순서)
resource "google_compute_external_vpn_gateway" "aws" {
  count = local.tunnels_enabled ? 1 : 0

  name            = local.n.gcp_peer_aws
  description     = "AWS Site-to-Site VPN tunnel outside IPs"
  redundancy_type = local.peer_redundancy_type
  labels          = local.labels

  dynamic "interface" {
    for_each = local.tunnels
    content {
      id         = interface.value.peer_interface
      ip_address = interface.value.aws_outside_ip
    }
  }
}

resource "google_compute_vpn_tunnel" "this" {
  for_each = local.tunnels

  name                            = each.value.name
  region                          = var.gcp_region
  vpn_gateway                     = google_compute_ha_vpn_gateway.this.id
  vpn_gateway_interface           = each.value.ha_vpn_interface
  peer_external_gateway           = google_compute_external_vpn_gateway.aws[0].id
  peer_external_gateway_interface = each.value.peer_interface
  # write-only: PSK 를 GCP state 에 저장하지 않음. PSK 를 바꿀 때는 shared_secrets_version 을 올림
  shared_secret_wo         = var.shared_secrets[each.value.index]
  shared_secret_wo_version = var.shared_secrets_version
  router                   = google_compute_router.this.id
  ike_version              = 2
  labels                   = local.labels
}

resource "google_compute_router_interface" "this" {
  for_each = local.tunnels

  name       = each.value.router_interface
  region     = var.gcp_region
  router     = google_compute_router.this.name
  ip_range   = each.value.router_ip_range
  vpn_tunnel = google_compute_vpn_tunnel.this[each.key].name
}

resource "google_compute_router_peer" "this" {
  for_each = local.tunnels

  name            = each.value.router_peer
  region          = var.gcp_region
  router          = google_compute_router.this.name
  interface       = google_compute_router_interface.this[each.key].name
  peer_ip_address = each.value.bgp_peer_ip
  peer_asn        = var.aws_asn
}

# AWS VPC 에서 들어오는 ICMP 만 허용 (연결 확인용 ping). TCP 는 열지 않음
# - DMS 는 Cloud SQL(PSA 피어링 쪽)이 RDS 로 먼저 접속하는 방향이라 이 VPC 방화벽과 무관
resource "google_compute_firewall" "icmp_from_aws" {
  count = var.allow_icmp_from_aws ? 1 : 0

  name          = "${module.naming.prefix}-pri-cmn-fw-allow-aws-icmp"
  description   = "Allow ICMP from AWS VPC over HA VPN (connectivity check)"
  network       = var.network_id
  direction     = "INGRESS"
  source_ranges = [var.aws_vpc_cidr]

  allow {
    protocol = "icmp"
  }
}
