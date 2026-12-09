# Child Module: required_providers 만 선언 (provider 블록 금지 — 루트 envs/gcp-prod 가 소유)
# google 제약은 GCP 루트 2개(bootstrap/gcp·envs/gcp-prod)와 같은 "~> 8.9"
terraform {
  required_version = ">= 1.11"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 8.9"
    }
  }
}
