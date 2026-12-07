# =============================================================================
# envs/gcp-prod — Google provider 설정
# =============================================================================

# [기본 provider] 대상 GCP 프로젝트(var.gcp_project_id)·서울 리전(var.gcp_region)에 리소스 생성
# - default_labels: 필수 라벨 11개 중 9개(project·env·cloud·dr_role·team·owner·cost_center·
#   managed_by·part)를 라벨을 지원하는 모든 리소스에 자동 부착
#   (나머지 tier·lifecycle 은 각 모듈이 module.naming.tier_tags["<tier>"] 로 리소스마다 붙임)
# - bootstrap/gcp 와 같은 이유로 module.naming.default_labels 를 그대로 사용
#   (tflint 태그 누락 규칙은 AWS 전용, naming 모듈이 소문자 lower() 처리한 값을 재사용)
# - aws provider 는 선언하지 않음: 이 루트는 GCP 리소스만 관리
provider "google" {
  project = var.gcp_project_id
  region  = var.gcp_region

  default_labels = module.naming.default_labels
}
