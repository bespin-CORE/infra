terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.9"
    }
    # ephemeral random_password (AUTH 토큰을 state에 남기지 않음)
    random = {
      source  = "hashicorp/random"
      version = "~> 3.7"
    }
  }
}
