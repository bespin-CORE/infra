# =============================================================================
# modules/gcp/iam — GCP 서비스 계정(GSA) 2개와 최소 권한
# - gke_node: GKE 노드용 (EKS 노드 역할 대응)
# - eso:      ESO 컨트롤러용, Workload Identity (EKS pod-identity eso 역할 대응)
# - 프로젝트 전체 권한(편집자·뷰어 등)은 주지 않음. 범위는 아래 표 (README "권한")
# =============================================================================

data "google_project" "this" {
  project_id = var.gcp_project_id
}

# -----------------------------------------------------------------------------
# GKE 노드 SA — 기본 Compute SA(편집자 권한) 대신 사용
# -----------------------------------------------------------------------------
resource "google_service_account" "gke_node" {
  project      = var.gcp_project_id
  account_id   = local.n.gcp_sa_gke_node
  display_name = "VetCore GKE node"
  description  = "GKE 노드 전용 최소 권한 SA (managed by modules/gcp/iam)"
}

# 노드 기본 동작(로그·지표 쓰기, 메타데이터)에 필요한 GKE 사전 정의 최소 역할
resource "google_project_iam_member" "gke_node_default" {
  project = var.gcp_project_id
  role    = "roles/container.defaultNodeServiceAccount"
  member  = google_service_account.gke_node.member
}

# 이미지 pull: 앱 저장소 1개에만 읽기
resource "google_artifact_registry_repository_iam_member" "gke_node_ar_reader" {
  count = var.artifact_registry_repository == null ? 0 : 1

  project    = var.gcp_project_id
  location   = var.artifact_registry_repository.location
  repository = var.artifact_registry_repository.name
  role       = "roles/artifactregistry.reader"
  member     = google_service_account.gke_node.member
}

# -----------------------------------------------------------------------------
# ESO SA — 지정한 시크릿 값 읽기만
# -----------------------------------------------------------------------------
resource "google_service_account" "eso" {
  project      = var.gcp_project_id
  account_id   = local.n.gcp_sa_eso
  display_name = "VetCore External Secrets Operator"
  description  = "ESO 전용, 지정 시크릿 읽기만 (managed by modules/gcp/iam)"
}

resource "google_project_iam_member" "eso_secret_accessor" {
  project = var.gcp_project_id
  role    = "roles/secretmanager.secretAccessor"
  member  = google_service_account.eso.member

  condition {
    title       = "vetcore-eso-secrets"
    description = "ESO 가 읽는 시크릿만 (modules/gcp/iam eso_secret_ids)"
    expression  = local.eso_secret_condition
  }
}

# KSA external-secrets/external-secrets → ESO GSA (EKS Pod Identity Association 대응)
resource "google_service_account_iam_member" "eso_workload_identity" {
  count = var.enable_workload_identity ? 1 : 0

  service_account_id = google_service_account.eso.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "serviceAccount:${var.workload_identity_pool}[${var.eso_namespace}/${var.eso_service_account}]"

  lifecycle {
    precondition {
      condition     = var.workload_identity_pool != null
      error_message = "enable_workload_identity = true 이면 workload_identity_pool(module.gke.workload_identity_pool)이 필요합니다."
    }
  }
}
