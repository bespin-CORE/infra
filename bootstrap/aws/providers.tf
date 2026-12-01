# =============================================================================
# bootstrap/aws — AWS provider 설정
# =============================================================================

# [기본 provider] 서울 리전(var.aws_region)에 state 버킷·KMS·IAM 리소스를 생성
# - default_tags: 필수 태그 11개 중 9개를 이 루트의 모든 AWS 리소스에 자동 부착
#   (나머지 tier·lifecycle 은 main.tf 의 local.resource_tags 로 리소스마다 붙임)
# - module.naming.default_tags 대신 var.* 로 만든 local.default_tags 를 쓰는 이유:
#   tflint 는 module 출력값을 평가하지 못해 aws_resource_missing_tags 규칙이 기본 태그를 보지 못함
#   (envs/aws-prod/providers.tf 와 같은 방식, 값은 modules/naming 의 default_tags 와 같음)
provider "aws" {
  region = var.aws_region

  default_tags {
    tags = local.default_tags
  }
}

# provider 기본 태그 9개. 값은 common_variables.tf 기본값(또는 tfvars)에서 옴
locals {
  default_tags = {
    project     = var.project
    env         = var.env
    cloud       = var.cloud
    dr_role     = var.dr_role
    team        = var.team
    owner       = var.owner
    cost_center = var.cost_center
    managed_by  = var.managed_by
    part        = var.part
  }
}
