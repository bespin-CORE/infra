# AWS 주 사이트 루트. 모듈 구성·추가 순서는 README.md

module "naming" {
  source = "../../modules/naming"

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

module "vpc" {
  source = "../../modules/aws/vpc"

  project       = var.project
  env           = var.env
  cloud         = var.cloud
  dr_role       = var.dr_role
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = "cmn"
  lifecycle_tag = var.lifecycle_tag
  part          = "network"

  enable_nat = var.vpc_enable_nat

  enable_mgmt_ec2                = var.vpc_enable_mgmt_ec2
  mgmt_instance_type             = var.vpc_mgmt_instance_type
  mgmt_root_volume_size_gb       = var.vpc_mgmt_root_volume_size_gb
  mgmt_extra_managed_policy_arns = var.vpc_mgmt_extra_managed_policy_arns
  mgmt_user_data                 = var.vpc_mgmt_install_k8s_tools ? file("${path.module}/../../scripts/setup-mgmt-ec2.sh") : null
}
