# =============================================================================
# bootstrap/gcp — Google provider 설정
# =============================================================================

# [기본 provider] 대상 GCP 프로젝트(var.gcp_project_id)·서울 리전(var.gcp_region)에 리소스 생성
# - default_labels: 필수 라벨 11개 중 9개(project·env·cloud·dr_role·team·owner·cost_center·
#   managed_by·part)를 라벨을 지원하는 모든 리소스에 자동 부착
#   (나머지 tier·lifecycle 은 main.tf 에서 module.naming.tier_tags["cmn"] 으로 리소스마다 붙임)
# - AWS 와 달리 module.naming.default_labels 를 바로 쓰는 이유: tflint 의 태그 누락 규칙
#   (aws_resource_missing_tags)은 AWS 전용이라 GCP 라벨은 module 출력값이어도 검사 영향이 없고,
#   naming 모듈이 라벨 규칙(소문자만 허용)에 맞춰 lower() 처리한 값을 그대로 재사용할 수 있음
provider "google" {
  project = var.gcp_project_id
  region  = var.gcp_region

  default_labels = module.naming.default_labels
}
