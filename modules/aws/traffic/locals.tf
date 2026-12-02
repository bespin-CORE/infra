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

data "aws_caller_identity" "current" {}

data "aws_elb_service_account" "current" {}

locals {
  names = {
    logs_s3     = "${module.naming.prefix}-sec-cmn-s3-logs-${var.bucket_suffix}"
    waf_logs_s3 = "aws-waf-logs-${module.naming.prefix}-cf-${var.bucket_suffix}"
    notice_s3   = "${module.naming.prefix}-sec-web-s3-notice-${var.bucket_suffix}"
  }

  # 11개 공통 태그 (tflint aws_resource_missing_tags 검사를 위해 var.* 로 직접 조합)
  cmn_tags = {
    project     = var.project
    env         = var.env
    cloud       = var.cloud
    dr_role     = var.dr_role
    team        = var.team
    owner       = var.owner
    cost_center = var.cost_center
    managed_by  = var.managed_by
    tier        = "cmn"
    lifecycle   = var.lifecycle_tag
    part        = var.part
  }

  web_tags = merge(local.cmn_tags, {
    tier = "web"
  })
}
