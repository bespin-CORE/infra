# =============================================================================
# envs/aws-prod — AWS provider 설정
# =============================================================================

# [기본 provider] 서울 리전(var.aws_region) 리소스용
# - default_tags: 필수 태그 11개 중 9개를 모든 AWS 리소스에 자동 부착 (tier·lifecycle 은 리소스별)
# - module.naming.default_tags 대신 var.* 로 만든 local.default_tags 를 쓰는 이유:
#   tflint 는 module 출력값을 평가하지 못해 aws_resource_missing_tags 가 기본 태그를 보지 못함
#   (정상 리소스가 실패하거나 검사를 건너뜀). 값은 modules/naming 의 default_tags 와 같음
provider "aws" {
  region = var.aws_region

  default_tags {
    tags = local.default_tags
  }
}

# [us-east-1 별칭 provider]
# - 왜 us-east-1 인가: CloudFront 용 WAF 로그 버킷·ACM 인증서·503 공지 버킷·Route 53 헬스체크 지표 등
#   글로벌 서비스 관련 리소스는 us-east-1 에서만 만들거나 조회할 수 있음
provider "aws" {
  alias  = "us_east_1"
  region = "us-east-1"

  default_tags {
    tags = local.default_tags
  }
}

# provider 기본 태그 9개 (두 provider 공용). 값은 modules/naming 의 default_tags 와 같음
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
