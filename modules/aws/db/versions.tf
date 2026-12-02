terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.9"
    }
    # 최종 스냅샷 이름 뒤에 붙일 값 (destroy 할 때마다 이름이 달라지게)
    random = {
      source  = "hashicorp/random"
      version = "~> 3.7"
    }
  }
}
