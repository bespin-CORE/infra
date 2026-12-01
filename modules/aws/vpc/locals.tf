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

  names = {
    vpc        = local.n.vpc
    igw        = local.n.igw
    sub_pub_2a = "${local.n.public_subnet_base}-2a"
    sub_pub_2c = "${local.n.public_subnet_base}-2c"
    sub_app_2a = "${local.n.app_subnet_base}-2a"
    sub_app_2c = "${local.n.app_subnet_base}-2c"
    sub_db_2a  = "${local.n.db_subnet_base}-2a"
    sub_db_2c  = "${local.n.db_subnet_base}-2c"
    nat_2a     = local.n.natgw_a
    nat_2c     = local.n.natgw_c
    eip_nat_2a = local.n.nat_eip_a
    eip_nat_2c = local.n.nat_eip_c
    rt_pub     = local.n.public_rt
    rt_app_2a  = "${local.n.private_rt}-2a"
    rt_app_2c  = "${local.n.private_rt}-2c"
    rt_db      = local.n.db_rt
    sg_mgmt    = local.n.ec2_mgmt_sg
    iam_mgmt   = local.n.ec2_mgmt_role
    ec2_mgmt   = local.n.ec2_mgmt
  }

  # 필수 11개 전부 직접 지정 (README "태그" 참고)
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

  subnets = {
    pub_2a = { az = "ap-northeast-2a", tier = "cmn", extra_tags = {} }
    pub_2c = { az = "ap-northeast-2c", tier = "cmn", extra_tags = {} }
    app_2a = { az = "ap-northeast-2a", tier = "app", extra_tags = local.app_subnet_tags }
    app_2c = { az = "ap-northeast-2c", tier = "app", extra_tags = local.app_subnet_tags }
    db_2a  = { az = "ap-northeast-2a", tier = "db", extra_tags = {} }
    db_2c  = { az = "ap-northeast-2c", tier = "db", extra_tags = {} }
  }

  app_subnet_tags = {
    "kubernetes.io/role/internal-elb" = "1"                 # LBC 내부 ALB 서브넷 자동 탐색
    "karpenter.sh/discovery"          = local.n.eks_cluster # EC2NodeClass.subnetSelectorTerms
  }

  azs = { "2a" = "ap-northeast-2a", "2c" = "ap-northeast-2c" }
}
