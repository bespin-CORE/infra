# =============================================================================
# modules/gcp/gke — GCP DR(대기) GKE Standard 클러스터와 노드 풀 2개
# - 구조는 modules/aws/eks 와 맞춤: 클러스터 1개 + 시스템 노드(np-system) + 앱 노드(np-app)
# - Pilot Light 최소 구성: 존 1개, np-system 1대 상시, np-app 평소 0대
# - EKS 에서 따로 설치하던 것은 GKE 내장 기능으로 대체 (README "EKS 와 대응")
#   Karpenter → np-app(GKE Cluster Autoscaler) / Fluent Bit → Cloud Logging / metrics-server·EBS CSI → 기본 내장
#   vpc-cni NetworkPolicy → Dataplane V2 / Pod Identity → Workload Identity
# =============================================================================

resource "google_container_cluster" "this" {
  name        = local.names["cluster"]
  description = "VetCore GCP DR standby cluster (managed by modules/gcp/gke)"
  location    = var.location

  deletion_protection = var.deletion_protection

  # 기본 노드 풀은 만들자마자 지우고 아래 노드 풀 2개만 씀 (노드 설정을 Terraform 에서 따로 관리)
  remove_default_node_pool = true
  initial_node_count       = 1

  # 지워질 임시 기본 풀도 기본 Compute SA(편집자 권한) 대신 최소 권한 노드 SA 로 띄움
  node_config {
    service_account = var.node_service_account_email
    oauth_scopes    = ["https://www.googleapis.com/auth/cloud-platform"]
    disk_size_gb    = var.node_disk_size_gb
    workload_metadata_config {
      mode = "GKE_METADATA"
    }
  }

  # 네트워크: modules/gcp/vpc 의 앱 서브넷 + 파드·서비스 보조 대역 (VPC-native)
  network         = var.network_self_link
  subnetwork      = var.subnet_self_link
  networking_mode = "VPC_NATIVE"

  ip_allocation_policy {
    cluster_secondary_range_name  = var.pods_range_name
    services_secondary_range_name = var.services_range_name
  }

  # Dataplane V2: NetworkPolicy 를 추가 설치 없이 지원 (EKS vpc-cni NetworkPolicy 대응)
  datapath_provider = "ADVANCED_DATAPATH"

  # 노드는 외부 IP 없음, 컨트롤 플레인은 관리 VM 대역에서만 접근 (EKS Private Only + 관리 EC2 대응)
  private_cluster_config {
    enable_private_nodes    = true
    enable_private_endpoint = var.enable_private_endpoint
  }

  master_authorized_networks_config {
    dynamic "cidr_blocks" {
      for_each = [
        for item in [
          { cidr_block = var.mgmt_subnet_cidr, display_name = "mgmt-vm" },
          var.app_subnet_cidr != null ? { cidr_block = var.app_subnet_cidr, display_name = "gke-nodes" } : null,
          var.pods_cidr != null ? { cidr_block = var.pods_cidr, display_name = "gke-pods" } : null,
        ] : item if item != null
      ]
      content {
        cidr_block   = cidr_blocks.value.cidr_block
        display_name = cidr_blocks.value.display_name
      }
    }
    gcp_public_cidrs_access_enabled      = false
    private_endpoint_enforcement_enabled = var.private_endpoint_enforcement_enabled
  }

  # Workload Identity: KSA → GSA (ESO 등). EKS Pod Identity 대응
  workload_identity_config {
    workload_pool = local.workload_pool
  }

  release_channel {
    channel = var.release_channel
  }

  enable_shielded_nodes = true

  # 내장 기능만 사용 (EKS 의 metrics-server·EBS CSI·Fluent Bit 대응)
  addons_config {
    http_load_balancing {
      disabled = false # 독립형 NEG(web Service) → modules/gcp/traffic 외부 LB 연결에 필요
    }
    horizontal_pod_autoscaling {
      disabled = false
    }
    gce_persistent_disk_csi_driver_config {
      enabled = true
    }
  }

  # 로그·지표는 Cloud Logging·Cloud Monitoring 만 (AWS 의 Fluent Bit·VictoriaMetrics 미설치)
  logging_config {
    enable_components = ["SYSTEM_COMPONENTS", "WORKLOADS"]
  }

  monitoring_config {
    enable_components = ["SYSTEM_COMPONENTS"]
    managed_prometheus {
      enabled = false
    }
  }

  # 노드 자동 프로비저닝(NAP)은 끄고, np-app 노드 풀의 Cluster Autoscaler 만 사용 (min 0 / max 6)

  resource_labels = local.labels

  lifecycle {
    # 임시 기본 풀용 node_config 는 생성 후 쓰이지 않음 → 변경 감지 제외 (재생성 방지)
    ignore_changes = [node_config, initial_node_count]

    precondition {
      condition     = length(local.names["cluster"]) <= 40
      error_message = "GKE 클러스터 이름은 40자 이하여야 합니다 (${local.names["cluster"]})."
    }

    precondition {
      condition     = !var.private_endpoint_enforcement_enabled || (var.app_subnet_cidr != null && var.pods_cidr != null)
      error_message = "private_endpoint_enforcement_enabled = true 일 때는 클러스터 내부(노드·파드) API 통신 허용을 위해 app_subnet_cidr 와 pods_cidr 를 지정해야 합니다."
    }
  }
}

# -----------------------------------------------------------------------------
# np-system: Argo CD·ESO 상주 (EKS ng-system 대응)
# -----------------------------------------------------------------------------
resource "google_container_node_pool" "system" {
  name     = local.names["np_system"]
  cluster  = google_container_cluster.this.id
  location = var.location

  # np_system_enabled=false 면 0대 (Cloud NAT 를 끄기 전에 먼저 내림)
  node_count = var.np_system_enabled ? var.np_system_node_count : 0

  lifecycle {
    precondition {
      condition     = length(local.names["np_system"]) <= 40
      error_message = "np-system 노드 풀 이름은 40자 이하여야 합니다 (${local.names["np_system"]})."
    }
  }

  management {
    auto_repair  = true
    auto_upgrade = true # 릴리스 채널 사용 시 필수
  }

  upgrade_settings {
    max_surge       = 1
    max_unavailable = 0
  }

  node_config {
    machine_type    = var.np_system_machine_type
    image_type      = "COS_CONTAINERD"
    disk_type       = "pd-balanced"
    disk_size_gb    = var.node_disk_size_gb
    service_account = var.node_service_account_email
    oauth_scopes    = ["https://www.googleapis.com/auth/cloud-platform"]

    labels          = local.node_role_system
    resource_labels = local.node_vm_labels

    # true 면 톨러레이션 없는 파드(앱)는 시스템 노드에 못 올라옴 (EKS ng_system_taint 대응)
    dynamic "taint" {
      for_each = var.np_system_taint ? [1] : []
      content {
        key    = "node-role"
        value  = "system"
        effect = "NO_SCHEDULE"
      }
    }

    workload_metadata_config {
      mode = "GKE_METADATA"
    }

    shielded_instance_config {
      enable_secure_boot          = true
      enable_integrity_monitoring = true
    }

    metadata = {
      disable-legacy-endpoints = "true"
    }
  }
}

# -----------------------------------------------------------------------------
# np-app: 앱 파드 전용, 평소 0대 (EKS Karpenter NodePool 대응)
# - Cluster Autoscaler(min 0 / max 6): gitops replicas 0 → 2(피크 4~6) PR 시 자동 증설, 0으로 내리면 자동 축소
# -----------------------------------------------------------------------------
resource "google_container_node_pool" "app" {
  name     = local.names["np_app"]
  cluster  = google_container_cluster.this.id
  location = var.location

  initial_node_count = var.np_app_min_node_count

  autoscaling {
    min_node_count = var.np_app_min_node_count
    max_node_count = var.np_app_max_node_count
  }

  lifecycle {
    ignore_changes = [initial_node_count]

    precondition {
      condition     = length(local.names["np_app"]) <= 40
      error_message = "np-app 노드 풀 이름은 40자 이하여야 합니다 (${local.names["np_app"]})."
    }
  }

  management {
    auto_repair  = true
    auto_upgrade = true
  }

  upgrade_settings {
    max_surge       = 1
    max_unavailable = 0
  }

  node_config {
    machine_type    = var.np_app_machine_type
    image_type      = "COS_CONTAINERD"
    disk_type       = "pd-balanced"
    disk_size_gb    = var.node_disk_size_gb
    service_account = var.node_service_account_email
    oauth_scopes    = ["https://www.googleapis.com/auth/cloud-platform"]

    # gitops overlays/gcp-prod 앱 Deployment 의 nodeSelector(node-role=app)와 짝
    labels          = local.node_role_app
    resource_labels = local.node_vm_labels

    # true 면 톨러레이션 없는 파드(kube-dns 등 kube-system)는 np-app 노드에 못 올라옴
    # → replicas=0 복귀 시 Cluster Autoscaler 가 np-app 노드를 0대로 안전하게 축소
    dynamic "taint" {
      for_each = var.np_app_taint ? [1] : []
      content {
        key    = "node-role"
        value  = "app"
        effect = "NO_SCHEDULE"
      }
    }

    workload_metadata_config {
      mode = "GKE_METADATA"
    }

    shielded_instance_config {
      enable_secure_boot          = true
      enable_integrity_monitoring = true
    }

    metadata = {
      disable-legacy-endpoints = "true"
    }
  }
}
