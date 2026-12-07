# =============================================================================
# bootstrap/gcp — Terraform·provider 버전 제약
# - required_version ">= 1.11": 레포 루트 .terraform-version(1.15.8)과 최소 버전을 맞춤
#   (bootstrap/aws 와 같은 팀 표준. GCS backend 는 버전 무관하게 네이티브 잠금을 지원)
# - provider 는 "~>"(비관적 제약)로 마이너 업데이트만 허용 → 메이저 변경으로 인한 깨짐 방지
# - 실제 설치 버전·해시는 같은 폴더 .terraform.lock.hcl 이 고정 → 로컬·CI 동일 버전 보장
#   (linux_amd64·windows_amd64·darwin_arm64 3개 플랫폼 해시 포함: CI·팀원 Windows/Mac 모두 init 가능)
# =============================================================================
terraform {
  required_version = ">= 1.11"

  required_providers {
    # state 버킷·API 활성화·WIF·서비스 계정·IAM 등 이 루트의 모든 리소스에 사용
    # [인수인계] "~> 7.0": AGENTS.md A4 의 GCP provider 기준, .tflint.hcl google 플러그인(0.30.0)과
    #   같은 메이저를 대상으로 함. envs/gcp-prod 도 같은 메이저로 맞춰 루트 간 스키마 차이를 없앨 것
    google = {
      source  = "hashicorp/google"
      version = "~> 7.0"
    }
  }
}
