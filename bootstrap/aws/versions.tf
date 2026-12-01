# =============================================================================
# bootstrap/aws — Terraform·provider 버전 제약
# - required_version ">= 1.11": 레포 루트 .terraform-version(1.15.8)과 최소 버전을 맞춤
#   (backend.tf 의 S3 네이티브 잠금 use_lockfile 은 1.10+ 기능, 팀 표준은 1.11 이상)
# - provider 는 "~>"(비관적 제약)로 마이너 업데이트만 허용 → 메이저 변경으로 인한 깨짐 방지
# - 실제 설치 버전·해시는 같은 폴더 .terraform.lock.hcl(6.74.0)이 고정 → 로컬·CI 동일 버전 보장
# =============================================================================
terraform {
  required_version = ">= 1.11"

  required_providers {
    # state 버킷·KMS·OIDC·IAM 등 이 루트의 모든 리소스에 사용
    # [인수인계] envs/aws-prod 와 같은 "~> 6.9" 로 맞춤: 루트마다 provider 메이저가 다르면
    #   같은 계정에서 스키마 차이로 plan 결과가 달라질 수 있음. lock 은 6.74.0 고정
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.9"
    }
  }
}
