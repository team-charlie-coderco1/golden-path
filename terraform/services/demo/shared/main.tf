terraform {
  required_version = ">= 1.15.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75.0"
    }
  }

  backend "s3" {
    bucket       = "golden-path-state-673664038538"
    key          = "services/demo/shared/terraform.tfstate"
    region       = "eu-west-2"
    encrypt      = true
    use_lockfile = true
  }
}

locals {
  default_tags = {
    Team        = "platform"
    Service     = "demo"
    Environment = "shared"
    CostCentre  = "engineering"
  }
}

provider "aws" {
  region              = "eu-west-2"
  allowed_account_ids = ["673664038538"]

  default_tags {
    tags = local.default_tags
  }
}

module "service_ecr" {
  source = "../../../modules/service-ecr"

  service_name = "demo"
  default_tags = local.default_tags
}
