# =============================================================================
# modules/naming — 출력값
# - 루트(envs/*, bootstrap/*)와 하위 모듈은 이름·태그를 직접 하드코딩하지 않고 여기 출력만 사용
# - 왜: 네이밍 규칙이 바뀌어도 이 모듈만 고치면 모든 리소스 이름·태그가 함께 바뀌도록 하기 위함
# =============================================================================

# 리소스 이름 공통 접두사 (vetcore-<cloud>-<env>), 개별 이름이 names 에 없을 때 조합용
output "prefix" {
  description = "Base resource name prefix (vetcore-<cloud>-<env>)"
  value       = local.prefix
}

# AWS provider default_tags 에 그대로 넣는 공통 태그 8개 → 모든 AWS 리소스에 자동 부착
# (.tflint.hcl 의 aws_resource_missing_tags 필수 태그 중 8개를 여기서 충족)
output "default_tags" {
  description = "AWS provider default_tags map (lowercase snake_case per naming-convention.md 4.1)"
  value       = local.common_meta
}

# GCP provider default_labels 용. GCP 라벨은 소문자만 허용되므로 common_meta 를 lower() 로 만들어 공유
output "default_labels" {
  description = "GCP provider default_labels map (lowercase snake_case)"
  value       = local.common_meta
}

# 리소스별로 붙이는 tier(web/app/db/cmn) + lifecycle 태그 (provider 기본 태그로는 구분 불가해 별도 제공)
# 사용 예: tags = module.naming.tier_tags["db"]
output "tier_tags" {
  description = "Per-tier resource tags/labels map containing tier and lifecycle"
  value       = local.tier_tags
}

# 표준 리소스 이름 맵. 사용 예: name = module.naming.names.vpc
output "names" {
  description = "Standardized resource names (including shortened names for length-limited resources)"
  value       = local.names
}
