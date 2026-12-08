# =============================================================================
# modules/gcp/registry — 출력값 (bespin-CORE/app CI 설정·루트 재출력용)
# - public 레포이므로 실제 출력값(프로젝트 ID 포함 URL·SA 이메일)을 PR·이슈에 붙이지 않음
# =============================================================================

# 레포지토리 ID (이름 부분만, 예: <prefix>-pri-cmn-ar)
output "repository_id" {
  description = "Artifact Registry 레포지토리 ID"
  value       = google_artifact_registry_repository.this.repository_id
}

# 레포지토리 전체 리소스 이름 (projects/.../locations/.../repositories/...) — IAM·gcloud 참조용
output "repository_name" {
  description = "Artifact Registry 레포지토리 전체 리소스 이름"
  value       = google_artifact_registry_repository.this.name
}

# docker push/pull 에 쓰는 이미지 경로 접두사 → app CI 의 이미지 이름 앞부분, GKE 매니페스트 image 값
output "repository_url" {
  description = "Docker 이미지 경로 접두사 (<region>-docker.pkg.dev/<project>/<repo>)"
  value       = "${var.gcp_region}-docker.pkg.dev/${var.gcp_project_id}/${google_artifact_registry_repository.this.repository_id}"
}

# app CI 의 google-github-actions/auth service_account 입력값
output "ci_push_sa_email" {
  description = "bespin-CORE/app CI 가 WIF 로 가장할 ci-push SA 이메일"
  value       = google_service_account.ci_push.email
}
