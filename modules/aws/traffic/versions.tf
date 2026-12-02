# Child Module: provider {} 블록 없이 required_providers 및 alias 만 선언
terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source                = "hashicorp/aws"
      version               = "~> 6.9"
      configuration_aliases = [aws.us_east_1]
    }
  }
}
