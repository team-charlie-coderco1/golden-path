# Kept layer: things that must survive a teardown of the cluster.
# Applied by a person from a saved plan, after a second person has read it.
# Never destroyed by terraform-destroy.yml (that only touches the platform state).

terraform {
  required_version = ">= 1.15.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75.0"
    }
  }

  # Copy this block from terraform/platform so the bucket and settings match.
  # Only the key is different: this layer has its own state file.
  backend "s3" {
    bucket       = "golden-path-state-673664038538"
    key          = "persistent/terraform.tfstate"
    region       = "eu-west-2"
    use_lockfile = true
    encrypt      = true
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = var.default_tags
  }
}
