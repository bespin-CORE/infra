# =============================================================================
# modules/gcp/gke/locals.tf — 내부 계산 값
# 이름, 라벨, 노드 배치 라벨 (modules/aws/eks/locals.tf 와 같은 구성)
# =============================================================================

# [네이밍 모듈] 이름의 단일 소스 (modules/gcp/vpc·modules/aws/eks 와 같은 방식: 모듈 안에서 직접 호출)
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
  # 이름. naming 에 GKE 키가 없어 같은 규칙(<prefix>-<zone>-<tier>-<resource>)으로 조합
  # (modules/naming 은 CI/CD 담당이라 건드리지 않음 → naming 에 키가 생기면 그쪽으로 옮김)
  # - GKE 클러스터·노드 풀 이름 상한 40자: vetcore-gcp-prod-pri-app-np-system = 34자
  names = {
    cluster   = "${module.naming.prefix}-pri-app-gke"       # EKS: ...-pri-app-eks
    np_system = "${module.naming.prefix}-pri-app-np-system" # EKS: ...-pri-app-ng-system
    np_app    = "${module.naming.prefix}-pri-app-np-app"    # EKS: Karpenter NodePool
  }

  # 리소스 라벨 (envs/gcp-prod README "리소스 라벨 규칙")
  # - 공통 8개는 루트 provider default_labels 가 붙이고, 여기서는 tier·lifecycle + 모듈 part
  labels = merge(module.naming.tier_tags[var.tier], { part = var.part })

  # 노드 VM 라벨(node_config.resource_labels)에는 provider default_labels 가 붙지 않음
  # → 공통 라벨까지 넣어 11개를 채움 (modules/gcp/vpc 의 disk_labels 와 같은 이유)
  node_vm_labels = merge(module.naming.default_labels, local.labels)

  # 쿠버네티스 노드 라벨: EKS 와 같은 키(node-role)로 맞춰 gitops nodeSelector 를 양쪽에서 같게 씀
  node_role_system = { "node-role" = "system" }
  node_role_app    = { "node-role" = "app" }

  # Workload Identity 풀 (ESO 등 KSA → GSA 연결, EKS 의 Pod Identity 대응)
  workload_pool = "${var.gcp_project_id}.svc.id.goog"
}
