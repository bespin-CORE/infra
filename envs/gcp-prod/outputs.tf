# =============================================================================
# envs/gcp-prod — 루트 출력값
# - 규칙: 모듈 출력은 "<모듈>_<출력>" 형식으로 다시 내보냄 (예: registry_repository_url, vpc_network_id)
#   → 후속 PR 에서 모듈을 붙일 때 이 형식으로 추가
# - public 레포이므로 출력값을 PR·이슈에 붙여 넣지 않음
# =============================================================================

# 이름 접두사 (<project>-gcp-<env>) — 리소스 이름 확인용
output "naming_prefix" {
  description = "GCP 리소스 이름 접두사"
  value       = module.naming.prefix
}

# provider default_labels 로 붙는 공통 라벨 9개 — 라벨 검증용
output "naming_default_labels" {
  description = "provider default_labels 로 붙는 공통 라벨"
  value       = module.naming.default_labels
}

# 현재 plan/apply 가 어느 Phase 인지 확인용 (변수를 참조해 tflint 미사용 변수 경고도 방지)
output "enable_cluster_resources" {
  description = "GKE 클러스터 의존 리소스 생성 여부 (Phase)"
  value       = var.enable_cluster_resources
}
