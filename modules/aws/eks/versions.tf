# =============================================================================
# modules/aws/eks/versions.tf — Terraform·AWS provider 버전 제약
# =============================================================================

# Child Module: provider {} 블록 없이 required_providers만 선언
terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.9" # aws_eks_cluster.deletion_protection 은 6.9 이상
    }
  }
}
