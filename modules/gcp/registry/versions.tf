# =============================================================================
# modules/gcp/registry — Terraform·Provider 버전 제약
# - Child Module 이므로 required_providers 만 선언하고 provider 블록은 두지 않음
#   (provider·default_labels·project 설정은 호출 루트 envs/gcp-prod 가 소유)
# - google 제약 "~> 8.9" 는 GCP 루트 2개(bootstrap/gcp·envs/gcp-prod)·modules/gcp/vpc 와 동일하게 맞춤
#   → 루트와 모듈 제약이 어긋나면 init 시 버전 충돌이 나므로 함께 올려야 함
# =============================================================================
terraform {
  required_version = ">= 1.11"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 8.9"
    }
  }
}
