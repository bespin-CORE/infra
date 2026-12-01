# =============================================================================
# modules/aws/iam/locals.tf — 공통 태그 11개, 노드 역할 공통 정책 목록
# =============================================================================

# [네이밍 모듈] 이름의 단일 소스 (modules/aws/vpc 와 같은 방식: 모듈 안에서 직접 호출)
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
  # 역할 이름 (modules/naming names.*)
  names = {
    iam_eks_cluster    = module.naming.names.eks_cluster_role
    iam_eks_node       = module.naming.names.eks_node_role
    iam_karpenter_node = module.naming.names.karpenter_node_role
  }

  # 11개 공통 태그 (common_variables.tf)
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

  # ng-system 노드와 Karpenter 앱 노드에 같은 정책 4개
  node_policy_arns = toset([
    "arn:aws:iam::aws:policy/AmazonEKSWorkerNodePolicy",
    "arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy", # vpc-cni는 노드 역할 권한 사용
    "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly",
    "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore",
  ])
}
