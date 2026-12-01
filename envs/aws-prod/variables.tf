# =============================================================================
# envs/aws-prod — 루트 전용 변수 (1단계)
# - 모든 루트 공통 변수는 common_variables.tf 에 있음 (여기에 중복 선언 금지)
# - 1단계에는 provider 리전만 필요. 모듈을 추가할 때 그 모듈 입력에 필요한 변수만 여기에 추가
# =============================================================================

# 기본 provider 리전. 주 사이트는 서울(ap-northeast-2)
# - tfvars 로 덮어쓸 수 있지만, backend.tf 의 state 리전과 CI(OIDC) 리전도 서울이므로 바꾸지 않는 것을 권장
variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "ap-northeast-2"
}
