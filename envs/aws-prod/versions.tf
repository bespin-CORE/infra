# =============================================================================
# envs/aws-prod — Terraform·provider 버전 제약
# - required_version ">= 1.11": 레포 루트 .terraform-version(1.15.8)과 최소 버전을 맞춤
#   (S3 backend use_lockfile 등 1.11 이상 기능을 backend.tf 에서 사용)
# - provider 버전은 "~>"(비관적 제약)로 마이너 업데이트만 허용 → 메이저 업그레이드로 인한 깨짐 방지
# - 실제 설치 버전·해시는 .terraform.lock.hcl 이 고정 (로컬·CI 동일 버전 보장)
# =============================================================================
terraform {
  required_version = ">= 1.11"

  required_providers {
    # AWS 주 사이트 리소스 전체에 사용
    # [인수인계] ~> 6.9 로 상향: 팀 기존 state 가 6.x provider 로 작성됐고,
    #   VPC 모듈이 6.x 전용 속성(route.odb_network_arn 등)을 사용 → 5.x 로는 plan/validate 실패. lock 은 6.74.0 고정
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.9"
    }
    # 이후 단계 모듈(예: DB 비밀번호·고유 접미사 생성)에서 사용 예정, lock 파일과 함께 미리 고정
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}
