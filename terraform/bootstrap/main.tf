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
    key          = "bootstrap/terraform.tfstate"
    region       = "eu-west-2"
    use_lockfile = true
    encrypt      = true
  }
}

variable "aws_region" {
  type    = string
  default = "eu-west-2"
}

# Only allow this code to run against the team AWS account.
provider "aws" {
  region              = var.aws_region
  allowed_account_ids = ["673664038538"]

  default_tags {
    tags = {
      Team        = "platform"
      Service     = "platform"
      Environment = "shared"
      CostCentre  = "engineering"
    }
  }
}

data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  bucket_arn = aws_s3_bucket.state.arn

  plan_role_arn         = "arn:aws:iam::${local.account_id}:role/team-charlie-terraform-plan"
  apply_role_arn        = "arn:aws:iam::${local.account_id}:role/team-charlie-terraform-apply"
  destroy_plan_role_arn = "arn:aws:iam::${local.account_id}:role/team-charlie-terraform-destroy-plan"
  destroy_role_arn      = "arn:aws:iam::${local.account_id}:role/team-charlie-terraform-destroy"

  # CHANGED: the "*" at the end matches any random hash AWS puts on the name.
  # If someone rebuilds the SSO permission set, the hash changes and the old
  # exact name would lock you out of your own state bucket.
  bootstrap_role_pattern = "arn:aws:iam::${local.account_id}:role/aws-reserved/sso.amazonaws.com/eu-west-2/AWSReservedSSO_TeamCharlie-Engineer-Permission_*"

  # Everyone who is allowed to touch the bucket at all.
  authorised_roles = [
    local.plan_role_arn,
    local.apply_role_arn,
    local.destroy_plan_role_arn,
    local.destroy_role_arn,
    local.bootstrap_role_pattern,
  ]

  # Only these can WRITE state files. Plan roles can take locks,
  # but must never change real state.
  state_write_roles = [
    local.apply_role_arn,
    local.destroy_role_arn,
    local.bootstrap_role_pattern,
  ]

  # Destroy roles are restricted to the shared platform state.
  destroy_roles = [
    local.destroy_plan_role_arn,
    local.destroy_role_arn,
  ]

  # CHANGED: patterns instead of a fixed list of keys.
  # A new service only needs a new state key. No edit to this file.
  #
  # Foundational state: only the human bootstrap role may touch it
  # (this includes the .tflock files that sit next to the state).
  foundational_all_arns = [
    "${local.bucket_arn}/bootstrap/*",
    "${local.bucket_arn}/oidc/*",
  ]

  # The same foundational keys, but ONLY the .tfstate files.
  # Used for the delete rule so lock files can still be cleaned up.
  foundational_tfstate_arns = [
    "${local.bucket_arn}/bootstrap/*.tfstate",
    "${local.bucket_arn}/oidc/*.tfstate",
  ]

  # Everyday state: platform (cluster) and services/<name>.
  # Ending in .tfstate means lock files (.tflock) do NOT match,
  # so the plan role can still take and release locks.
  env_tfstate_arns = [
    "${local.bucket_arn}/platform/*.tfstate",
    "${local.bucket_arn}/services/*.tfstate",
  ]
}

# ---------------------------------------------------------------------------
# The bucket that stores Terraform state
# ---------------------------------------------------------------------------
resource "aws_s3_bucket" "state" {
  bucket = "golden-path-state-${local.account_id}"

  # CHANGED: stops "terraform destroy" from deleting the bucket.
  # force_destroy = false only protects a bucket that has files in it.
  # This protects it always.
  lifecycle {
    prevent_destroy = true
  }
}

# CHANGED: turns off old-style file permissions (ACLs) completely.
resource "aws_s3_bucket_ownership_controls" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# Keep every old version of the state file, so you can undo a mistake.
resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket = aws_s3_bucket.state.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# ---------------------------------------------------------------------------
# Bucket policy: extra safety rules on top of normal IAM permissions.
# Every statement here is a DENY. Access itself is given by IAM policies.
# ---------------------------------------------------------------------------
resource "aws_s3_bucket_policy" "state" {
  bucket = aws_s3_bucket.state.id

  depends_on = [
    aws_s3_bucket_public_access_block.state
  ]

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      # Rule 1: no plain HTTP, only encrypted connections.
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = [local.bucket_arn, "${local.bucket_arn}/*"]

        Condition = {
          Bool = {
            "aws:SecureTransport"       = "false"
            "aws:PrincipalIsAWSService" = "false"
          }
        }
      },

      # Rule 2: only authorised roles may list the bucket.
      # CHANGED: ArnNotLike (not ArnNotEquals) so the "*" pattern works.
      {
        Sid       = "DenyUnauthorisedListing"
        Effect    = "Deny"
        Principal = "*"
        Action    = ["s3:ListBucket", "s3:ListBucketVersions"]
        Resource  = local.bucket_arn

        Condition = {
          ArnNotLike = {
            "aws:PrincipalArn" = local.authorised_roles
          }
        }
      },

      # Rule 3: only authorised roles may touch any file.
      {
        Sid       = "DenyUnauthorisedObjectAccess"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = "${local.bucket_arn}/*"

        Condition = {
          ArnNotLike = {
            "aws:PrincipalArn" = local.authorised_roles
          }
        }
      },

      # Rule 4: pipelines cannot change bootstrap/ or oidc/ state.
      # Why: those hold the pipeline's own roles. If a pipeline could edit
      # them, it could give itself more power.
      {
        Sid       = "ProtectFoundationalState"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = local.foundational_all_arns

        Condition = {
          ArnNotLike = {
            "aws:PrincipalArn" = local.bootstrap_role_pattern
          }
        }
      },

      # Rule 5: only apply, destroy and bootstrap may write state,
      # subject to the destroy role restrictions below.
      {
        Sid       = "DenyUnauthorisedStateWrite"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:PutObject"
        Resource  = local.env_tfstate_arns

        Condition = {
          ArnNotLike = {
            "aws:PrincipalArn" = local.state_write_roles
          }
        }
      },

      # Rule 6: nobody can delete state files (or their old versions).
      # Lock files are not listed, so they can still be cleaned up.
      #
      # WARNING for the end of the project: this also stops YOU from emptying
      # the bucket. To shut everything down, remove this statement, apply,
      # and only then empty and delete the bucket.
      {
        Sid       = "DenyStateDeletion"
        Effect    = "Deny"
        Principal = "*"
        Action    = ["s3:DeleteObject", "s3:DeleteObjectVersion"]

        Resource = concat(
          local.env_tfstate_arns,
          local.foundational_tfstate_arns
        )
      },

      # Rule 7: destroy roles cannot access state belonging to other roots.
      {
        Sid       = "RestrictDestroyRolesToPlatformState"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"

        NotResource = [
          local.bucket_arn,
          "${local.bucket_arn}/platform/terraform.tfstate",
          "${local.bucket_arn}/platform/terraform.tfstate.tflock",
        ]

        Condition = {
          ArnEquals = {
            "aws:PrincipalArn" = local.destroy_roles
          }
        }
      },

      # Rule 8: destroy roles cannot list state outside the platform prefix.
      {
        Sid       = "RestrictDestroyRoleListing"
        Effect    = "Deny"
        Principal = "*"
        Action    = ["s3:ListBucket", "s3:ListBucketVersions"]
        Resource  = local.bucket_arn

        Condition = {
          ArnEquals = {
            "aws:PrincipalArn" = local.destroy_roles
          }

          StringNotLike = {
            "s3:prefix" = ["platform/*"]
          }
        }
      },

      # Rule 9: destroy roles cannot modify the state bucket itself.
      {
        Sid       = "ProtectStateBucketFromDestroyRoles"
        Effect    = "Deny"
        Principal = "*"

        NotAction = [
          "s3:ListBucket",
          "s3:ListBucketVersions",
          "s3:GetBucketLocation",
        ]

        Resource = local.bucket_arn

        Condition = {
          ArnEquals = {
            "aws:PrincipalArn" = local.destroy_roles
          }
        }
      }
    ]
  })
}

# ---------------------------------------------------------------------------
# REMOVED: the ECR repository used to be here.
#This root is applied only by a person. If ECR repos lived here, nobody could
# create an image repository for a new service without a person running
# Terraform, which breaks the "no tickets" goal. Each service creates its own
# repo from terraform/services/<name>, using the modules/ecr module.