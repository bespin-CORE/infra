# =============================================================================
# modules/gcp/iam/variables.tf — 모듈 전용 입력 (공통 11개는 common_variables.tf)
# =============================================================================

variable "gcp_project_id" {
  description = "GCP 프로젝트 ID. 루트 var.gcp_project_id"
  type        = string
}

# -----------------------------------------------------------------------------
# GKE 노드 SA
# -----------------------------------------------------------------------------

variable "artifact_registry_repository" {
  description = <<-EOT
    노드 SA 에 읽기 권한을 줄 Artifact Registry 저장소 (module.registry 출력).
    저장소 1개에만 reader 를 붙임 (프로젝트 전체 reader 아님).
    null 이면 바인딩을 만들지 않음 (registry 모듈 적용 전) → 그동안 노드는 이미지를 받지 못함
  EOT
  type = object({
    location = string
    name     = string
  })
  default = null
}

# -----------------------------------------------------------------------------
# ESO SA (EKS pod-identity eso 역할 대응)
# -----------------------------------------------------------------------------

variable "eso_secret_ids" {
  description = "ESO 가 읽을 수 있는 Secret Manager 시크릿 ID 목록. null 이면 naming 의 gcp_secret_db_app·gcp_secret_mail 과 <project>-<env>-slack (빈 목록 불가)"
  type        = list(string)
  default     = null

  validation {
    condition     = var.eso_secret_ids == null ? true : (length(var.eso_secret_ids) > 0 && alltrue([for s in var.eso_secret_ids : s == null ? false : trimspace(s) != ""]))
    error_message = "eso_secret_ids 는 null 이거나 비어 있지 않은 시크릿 ID 를 최소 1개 이상 포함해야 합니다."
  }
}

variable "eso_namespace" {
  description = "ESO 컨트롤러 네임스페이스 (gitops platform/gcp/eso 와 같게)"
  type        = string
  default     = "external-secrets"
}

variable "eso_service_account" {
  description = "ESO 컨트롤러 KSA 이름 (gitops platform/gcp/eso/values.yaml serviceAccount.name 과 같게)"
  type        = string
  default     = "external-secrets"
}

# -----------------------------------------------------------------------------
# Workload Identity 바인딩 (GKE 생성 뒤)
# -----------------------------------------------------------------------------

variable "enable_workload_identity" {
  description = <<-EOT
    true 면 KSA → GSA Workload Identity 바인딩 생성.
    WI 풀(<project>.svc.id.goog)은 WI 를 켠 GKE 클러스터가 생겨야 존재하므로
    Phase 2(enable_cluster_resources = true)에서만 켬
  EOT
  type        = bool
  default     = false
}

variable "workload_identity_pool" {
  description = "WI 풀 (module.gke.workload_identity_pool). enable_workload_identity = true 일 때 필수"
  type        = string
  default     = null
}
