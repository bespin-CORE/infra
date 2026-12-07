# =============================================================================
# modules/gcp/vpc — GCP DR(대기) 사이트 네트워크와 관리 VM
# - default VPC 는 쓰지 않음 (AGENTS.md: 커스텀 VPC 방화벽만 정의)
# - 라벨을 지원하는 리소스(관리 VM·디스크·PSA 주소)에만 local.labels 를 붙임
# =============================================================================

resource "google_compute_network" "this" {
  name                    = local.n.vpc
  description             = "VetCore GCP DR custom VPC (managed by modules/gcp/vpc)"
  auto_create_subnetworks = false
  # 단일 리전(서울) 구성. Cloud Router(BGP)가 배우는 AWS 경로도 이 리전에서만 쓰임
  routing_mode = "REGIONAL"
}

# -----------------------------------------------------------------------------
# 서브넷
# -----------------------------------------------------------------------------

# 앱 서브넷: GKE 노드 기본 대역 + 파드(·서비스) 보조 대역 (VPC-native)
# - private_ip_google_access: 외부 IP 없는 노드가 Artifact Registry·Google API 에 NAT 없이 접근
resource "google_compute_subnetwork" "app" {
  name                     = local.n.gcp_app_subnet
  description              = "GKE nodes (primary) + pods/services (secondary)"
  network                  = google_compute_network.this.id
  region                   = var.gcp_region
  ip_cidr_range            = var.app_subnet_cidr
  private_ip_google_access = true

  secondary_ip_range {
    range_name    = "pods"
    ip_cidr_range = var.gke_pods_cidr
  }

  # null 이면 GKE 관리형 기본 서비스 대역 사용 (README "CIDR")
  dynamic "secondary_ip_range" {
    for_each = var.gke_services_cidr == null ? [] : [var.gke_services_cidr]
    content {
      range_name    = "services"
      ip_cidr_range = secondary_ip_range.value
    }
  }
}

# 관리 서브넷: 관리 VM 전용 (GKE 노드 대역과 분리해 방화벽 대상·IP 소비를 나눔)
resource "google_compute_subnetwork" "mgmt" {
  name                     = local.n.gcp_mgmt_subnet
  description              = "Management VM (IAP SSH only)"
  network                  = google_compute_network.this.id
  region                   = var.gcp_region
  ip_cidr_range            = var.mgmt_subnet_cidr
  private_ip_google_access = true
}

# -----------------------------------------------------------------------------
# Private Services Access (Cloud SQL 비공개 IP·DMS)
# -----------------------------------------------------------------------------

resource "google_compute_global_address" "psa" {
  name          = local.n.gcp_psa
  description   = "PSA reserved range for Cloud SQL (DMS replication target)"
  purpose       = "VPC_PEERING"
  address_type  = "INTERNAL"
  address       = local.psa_address
  prefix_length = local.psa_prefix_length
  network       = google_compute_network.this.id
  labels        = local.psa_labels
}

resource "google_service_networking_connection" "psa" {
  network                 = google_compute_network.this.id
  service                 = "servicenetworking.googleapis.com"
  reserved_peering_ranges = [google_compute_global_address.psa.name]
}

# Cloud SQL 쪽(Google 관리 VPC)이 이 VPC 의 커스텀 경로(VPN 으로 배운 AWS 대역)를 받아야
# DMS 가 VPN 경유로 RDS 에 접속할 수 있음 → export_custom_routes = true
resource "google_compute_network_peering_routes_config" "psa" {
  network              = google_compute_network.this.name
  peering              = google_service_networking_connection.psa.peering
  import_custom_routes = true
  export_custom_routes = true
}

# -----------------------------------------------------------------------------
# Cloud NAT (VPN BGP 라우터와 분리한 전용 라우터)
# -----------------------------------------------------------------------------

# 라우터는 NAT 를 꺼도 유지 (다시 켤 때 같은 이름으로 NAT 만 생성)
resource "google_compute_router" "nat" {
  name        = local.n.gcp_nat_router
  description = "Cloud NAT router (separate from the VPN BGP router)"
  network     = google_compute_network.this.id
  region      = var.gcp_region
}

resource "google_compute_router_nat" "this" {
  count = var.enable_nat ? 1 : 0

  name                               = local.n.gcp_nat
  router                             = google_compute_router.nat.name
  region                             = var.gcp_region
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "ALL_SUBNETWORKS_ALL_IP_RANGES"

  # 오류(포트 고갈 등)만 기록해 로그 비용을 줄임
  log_config {
    enable = true
    filter = "ERRORS_ONLY"
  }
}

# -----------------------------------------------------------------------------
# 방화벽 (VPC 기본 동작: 인바운드 전부 거부 · 아웃바운드 전부 허용)
# -----------------------------------------------------------------------------

# SSH 예외는 IAP TCP 포워딩 대역 → 관리 VM 태그만 (AGENTS.md A8)
resource "google_compute_firewall" "iap_ssh" {
  name          = local.n.gcp_fw_iap_ssh
  description   = "Allow SSH only from the IAP TCP forwarding range to the management VM"
  network       = google_compute_network.this.id
  direction     = "INGRESS"
  source_ranges = [local.iap_tcp_forwarding_range]
  target_tags   = [local.mgmt_network_tag]

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }
}

# GCP 외부 Application LB 헬스체크 → GKE 독립형(standalone) NEG 엔드포인트(파드 IP:컨테이너 포트)
# - 독립형 NEG 는 GKE 가 헬스체크 방화벽을 만들어 주지 않음 (Ingress 컨트롤러가 만드는 경우와 달리 직접 생성)
#   → GCP 쪽은 GKE Ingress 를 쓰지 않으므로(gitops overlays/gcp-prod: Service NEG 어노테이션) 자동 규칙과 중복 없음
# - 도착지를 파드 대역으로 제한: 노드·관리 VM 의 기본 IP 로는 열리지 않음
# - 대상 태그 없음: 파드 IP 는 노드의 alias IP 라 노드 태그를 모듈 간에 맞출 필요가 없게 함
resource "google_compute_firewall" "allow_hc" {
  name               = local.n.gcp_fw_allow_hc
  description        = "Allow Google Cloud LB health check probers to GKE standalone NEG endpoints (Pod IPs)"
  network            = google_compute_network.this.id
  direction          = "INGRESS"
  source_ranges      = local.lb_health_check_ranges
  destination_ranges = [var.gke_pods_cidr]

  allow {
    protocol = "tcp"
    ports    = var.lb_health_check_ports
  }
}

# -----------------------------------------------------------------------------
# 관리 VM (외부 IP 없음, IAP SSH 만, 평소 중지)
# -----------------------------------------------------------------------------

# - service_account 블록 없음: VM 에 GCP 권한을 주지 않음.
#   kubectl·gcloud 는 접속한 사람이 자기 계정으로 `gcloud auth login` 해서 씀 (권한 추적이 사람 단위로 남음)
# - OS Login: SSH 키를 메타데이터에 두지 않고 IAM 으로 접속 권한 관리
resource "google_compute_instance" "mgmt" {
  count = var.enable_mgmt_vm ? 1 : 0

  name                      = local.n.gcp_vm_mgmt
  zone                      = local.mgmt_vm_zone
  machine_type              = var.mgmt_vm_machine_type
  desired_status            = var.mgmt_vm_desired_status
  allow_stopping_for_update = true
  tags                      = [local.mgmt_network_tag]
  labels                    = local.labels

  boot_disk {
    initialize_params {
      image  = "ubuntu-os-cloud/ubuntu-2404-lts-amd64"
      size   = var.mgmt_vm_disk_size_gb
      type   = "pd-balanced"
      labels = local.disk_labels
    }
  }

  # 외부 IP 없음 (access_config 블록 없음) → 아웃바운드는 Cloud NAT
  network_interface {
    subnetwork = google_compute_subnetwork.mgmt.id
  }

  shielded_instance_config {
    enable_secure_boot          = true
    enable_vtpm                 = true
    enable_integrity_monitoring = true
  }

  metadata = {
    enable-oslogin         = "TRUE"
    block-project-ssh-keys = "TRUE"
  }

  metadata_startup_script = var.mgmt_vm_startup_script

  # 새 이미지가 나와도 VM 을 다시 만들지 않음 (AWS 관리 EC2 의 ami ignore_changes 와 같은 이유)
  lifecycle {
    ignore_changes = [boot_disk[0].initialize_params[0].image, metadata_startup_script]
  }

  # NAT 가 있어야 최초 부팅 스크립트가 패키지를 받을 수 있음
  depends_on = [google_compute_router_nat.this]
}
