# =============================================================================
# envs/gcp-prod — Terraform·provider 버전 제약
# - required_version ">= 1.11": 레포 루트 .terraform-version(1.15.8)과 최소 버전을 맞춤
#   (bootstrap/gcp·envs/aws-prod 와 같은 팀 표준)
# - provider 는 "~>"(비관적 제약)로 마이너 업데이트만 허용 → 메이저 변경으로 인한 깨짐 방지
# - 실제 설치 버전·해시는 같은 폴더 .terraform.lock.hcl 이 고정 → 로컬·CI 동일 버전 보장
#   (linux_amd64·windows_amd64·darwin_arm64 3개 플랫폼 해시 포함: CI·팀원 Windows/Mac 모두 init 가능)
# - 이 루트는 GCP 전용: aws provider 를 선언하지 않음 (AWS 값은 tfvars 로만 받음)
# =============================================================================
terraform {
  required_version = ">= 1.11"

  required_providers {
    # [인수인계] "~> 8.9": bootstrap/gcp 와 같은 메이저·최소 버전 (lock 은 8.12.0 고정)
    #   - 루트 간 provider 스키마 차이를 없애기 위해 두 GCP 루트를 항상 함께 올릴 것
    #   - 이후 붙일 modules/gcp/* 의 versions.tf 도 같은 제약("~> 8.9")으로 맞출 것
    google = {
      source  = "hashicorp/google"
      version = "~> 8.9"
    }
  }
}
