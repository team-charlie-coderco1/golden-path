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
    key          = "tests/image-signing/terraform.tfstate"
    region       = "eu-west-2"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region              = "eu-west-2"
  allowed_account_ids = ["673664038538"]

  default_tags {
    tags = {
      Team        = "platform"
      Service     = "image-signing-test"
      Environment = "dev"
      CostCentre  = "engineering"
    }
  }
}

module "ecr" {
  source          = "../../../terraform/modules/ecr"
  repository_name = "img-01-test"
  max_image_count = 10
}

resource "aws_iam_role" "publisher" {
  name = "team-charlie-img-01-publish"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Federated = "arn:aws:iam::673664038538:oidc-provider/token.actions.githubusercontent.com"
        }
        Action = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
            "token.actions.githubusercontent.com:sub" = "repo:team-charlie-coderco1@368237600/golden-path@1478510907:ref:refs/heads/main"
          }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "publisher" {
  name = "team-charlie-img-01-ecr"
  role = aws_iam_role.publisher.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ECRAuthentication"
        Effect   = "Allow"
        Action   = "ecr:GetAuthorizationToken"
        Resource = "*"
        Condition = {
          StringEquals = {
            "aws:RequestedRegion" = "eu-west-2"
          }
        }
      },
      {
        Sid    = "PublishAndVerifyTestImages"
        Effect = "Allow"
        Action = [
          "ecr:BatchCheckLayerAvailability",
          "ecr:BatchGetImage",
          "ecr:CompleteLayerUpload",
          "ecr:DescribeImages",
          "ecr:GetDownloadUrlForLayer",
          "ecr:InitiateLayerUpload",
          "ecr:PutImage",
          "ecr:UploadLayerPart"
        ]
        Resource = module.ecr.repository_arn
      }
    ]
  })
}

output "repository_url" {
  value = module.ecr.repository_url
}

output "publisher_role_arn" {
  value = aws_iam_role.publisher.arn
}
