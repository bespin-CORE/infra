# =============================================================================
# envs/aws-prod — AWS provider 설정
# =============================================================================

# [기본 provider] 서울 리전(var.aws_region) 리소스용
# - default_tags: modules/naming 의 공통 태그 8개를 모든 AWS 리소스에 자동 부착
#   → 리소스마다 태그를 반복 작성하지 않고, tflint aws_resource_missing_tags 규칙도 충족
provider "aws" {
  region = var.aws_region

  default_tags {
    tags = module.naming.default_tags
  }
}

# [us-east-1 별칭 provider] 1단계에서는 아직 쓰는 리소스가 없지만 의도적으로 유지함
# - 왜 us-east-1 인가: CloudFront 에 붙이는 ACM 인증서, Route 53 헬스체크의 CloudWatch 지표 등
#   글로벌 서비스 관련 리소스는 us-east-1 에서만 만들거나 조회할 수 있음
# - 왜 지금 넣어 두는가: 다음 단계에서 modules/aws/edge(CloudFront·ACM)와
#   modules/aws/traffic(Route 53·알람) 모듈을 추가할 때
#   providers = { aws.us_east_1 = aws.us_east_1 } 로 즉시 넘겨 쓰기 위함
# - 리소스가 없으므로 plan·apply 결과에는 영향 없음 (태그 규칙도 기본 provider 와 동일)
provider "aws" {
  alias  = "us_east_1"
  region = "us-east-1"

  default_tags {
    tags = module.naming.default_tags
  }
}
