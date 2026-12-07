# =============================================================================
# bootstrap/gcp — 출력값
# - 이 값들은 다른 루트·CI 설정에 옮겨 적는 용도 (apply 후 `terraform output` 으로 확인)
# - public 레포 규칙: 출력값(버킷 이름·프로젝트 번호가 든 리소스 이름·SA 이메일)을
#   PR·이슈·커밋에 붙여 넣지 않음
# =============================================================================

# envs/gcp-prod 등 다른 GCP 루트의 `-backend-config="bucket=..."`,
# Makefile GCP_STATE_BUCKET, GitHub 레포 변수 GCP_STATE_BUCKET 에 넣을 값
output "state_bucket_name" {
  description = "Terraform 원격 state GCS 버킷 이름"
  value       = google_storage_bucket.tfstate.name
}

# projects/<번호>/locations/global/workloadIdentityPools/<pool>
# - 다른 SA(예: bespin-CORE/app 의 ci-push SA)가 principalSet 바인딩을 만들 때 참조
output "wif_pool_name" {
  description = "GitHub Actions Workload Identity Pool 전체 리소스 이름"
  value       = google_iam_workload_identity_pool.github.name
}

# GitHub 레포 변수 GCP_WIF_PROVIDER 에 넣을 값
# - google-github-actions/auth 의 workload_identity_provider 입력값
output "wif_provider_name" {
  description = "GitHub Actions Workload Identity Pool Provider 전체 리소스 이름"
  value       = google_iam_workload_identity_pool_provider.github.name
}

# GitHub 레포 변수 GCP_CI_PLAN_SA_EMAIL 에 넣을 값
# - google-github-actions/auth 의 service_account 입력값 (plan.yml·drift.yml 이 가장하는 SA)
output "ci_plan_sa_email" {
  description = "읽기 전용 CI plan 서비스 계정 이메일"
  value       = google_service_account.ci_plan.email
}
