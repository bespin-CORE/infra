# =============================================================================
# modules/aws/registry — Terraform·provider 버전 제약
# - 무엇: 이 Child Module 이 쓰는 provider 소스·버전만 선언 (provider {} 블록 없음)
# - 왜: provider 설정(리전·default_tags·인증)은 호출하는 루트(envs/aws-prod)가 한 곳에서 관리하고,
#   모듈은 버전 제약만 맞춰 루트와 같은 provider 를 물려받기 위함 (.terraform.lock.hcl 6.x 고정과 일치)
# =============================================================================
terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.9"
    }
  }
}
