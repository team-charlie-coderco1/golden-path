terraform {
  required_version = ">= 1.15.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75.0"
    }
  }

  # The key below is a placeholder. The front door puts the real key in each new stack,
  # and the pipeline also sets it at init.
  backend "s3" {
    bucket       = "golden-path-state-673664038538"
    key          = "services/example-service/example-env/terraform.tfstate"
    region       = "eu-west-2"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = var.default_tags
  }
}
