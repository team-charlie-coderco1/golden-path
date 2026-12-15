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
    key          = "oidc/terraform.tfstate"
    region       = "eu-west-2"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region              = "eu-west-2"
  allowed_account_ids = ["673664038538"]

  # CHANGED: added tags so these roles show up in the cost report.
  # Same names as the bootstrap file, so Dan's report has one column per tag.
  default_tags {
    tags = {
      Team        = "platform"
      Service     = "platform"
      Environment = "shared"
      CostCentre  = "engineering"
    }
  }
}

locals {
  # GitHub sends the owner and repo ID numbers in the token's sub claim for this repo.
  # The live roles use this format and the PR check passes against it.
  # The plain format (repo:owner/name) does not match, so don't use it.
  github_owner    = "team-charlie-coderco1"
  github_owner_id = "368237600"
  github_repo     = "golden-path"
  github_repo_id  = "1478510907"
  github_subject  = "repo:${local.github_owner}@${local.github_owner_id}/${local.github_repo}@${local.github_repo_id}"

  state_bucket = "golden-path-state-673664038538"
  bucket_arn   = "arn:aws:s3:::${local.state_bucket}"

  # CHANGED: patterns instead of a fixed list of keys (var.state_keys is gone).
  # A new service needs a new state key but NO edit to this file.
  state_arns = [
    "${local.bucket_arn}/platform/*.tfstate",
    "${local.bucket_arn}/services/*.tfstate",
  ]

  lock_arns = [
    "${local.bucket_arn}/platform/*.tflock",
    "${local.bucket_arn}/services/*.tflock",
  ]

  list_prefixes = ["platform/*", "services/*"]
}

resource "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"

  client_id_list = [
    "sts.amazonaws.com"
  ]
}

# ---------------------------------------------------------------------------
# Plan role: runs on pull requests. Can read, can never change real state.
# ---------------------------------------------------------------------------
resource "aws_iam_role" "terraform_plan" {
  name = "team-charlie-terraform-plan"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Federated = aws_iam_openid_connect_provider.github.arn
        }
        Action = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
            # ID-based format: this is what GitHub sends for this repo.
            "token.actions.githubusercontent.com:sub" = "${local.github_subject}:pull_request"
          }
        }
      }
    ]
  })
}

# CHANGED: plan must be able to LOOK at your AWS account to compare it with
# your code. ReadOnlyAccess is broad, so narrow it later.
resource "aws_iam_role_policy_attachment" "plan_read_only" {
  role       = aws_iam_role.terraform_plan.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

resource "aws_iam_role_policy" "plan_state" {
  name = "team-charlie-terraform-plan-state"
  role = aws_iam_role.terraform_plan.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = local.bucket_arn
        Condition = {
          # CHANGED: StringLike so the "*" works.
          StringLike = {
            "s3:prefix" = local.list_prefixes
          }
        }
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject"]
        Resource = local.state_arns
      },
      {
        # Lock files only. Plan can lock and unlock, but never write state.
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:PutObject",
          "s3:DeleteObject"
        ]
        Resource = local.lock_arns
      }
    ]
  })
}

# ---------------------------------------------------------------------------
# Apply role: runs only on the main branch, after a merge.
# ---------------------------------------------------------------------------
resource "aws_iam_role" "terraform_apply" {
  name = "team-charlie-terraform-apply"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Federated = aws_iam_openid_connect_provider.github.arn
        }
        Action = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
            # ID-based format: this is what GitHub sends for this repo.
            "token.actions.githubusercontent.com:sub" = "${local.github_subject}:ref:refs/heads/main"
          }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "apply_state" {
  name = "team-charlie-terraform-apply-state"
  role = aws_iam_role.terraform_apply.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = local.bucket_arn
        Condition = {
          StringLike = {
            "s3:prefix" = local.list_prefixes
          }
        }
      },
      {
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:PutObject"
        ]
        Resource = local.state_arns
      },
      {
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:PutObject",
          "s3:DeleteObject"
        ]
        Resource = local.lock_arns
      }
    ]
  })
}

# NOT HERE YET: the permission to actually build things (VPC, EKS).
# Right now the apply role can only touch state. Add a carefully scoped
# policy when you reach the cluster work. Do not use AdministratorAccess.

output "plan_role_arn" {
  value = aws_iam_role.terraform_plan.arn
}

output "apply_role_arn" {
  value = aws_iam_role.terraform_apply.arn
}

output "oidc_provider_arn" {
  value = aws_iam_openid_connect_provider.github.arn
}