# One image repository per service, and one role that lets that service's GitHub repository
# push images to it. Nothing else.
#
# The image is built once and promoted from dev to prod, so there is one repository per service,
# not one per environment.

data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

locals {
  repository_name = "linkly-svc-${var.service_name}"
  role_name       = "linkly-svc-${var.service_name}-publish"
  github_repo     = var.github_repo == "" ? var.service_name : var.github_repo
  account_id      = data.aws_caller_identity.current.account_id
  partition       = data.aws_partition.current.partition
  boundary_arn    = "arn:${local.partition}:iam::${local.account_id}:policy/linkly-service-permissions-boundary"
  # Built from the account ID, so no extra IAM read permission is needed.
  oidc_provider_arn = "arn:${local.partition}:iam::${local.account_id}:oidc-provider/token.actions.githubusercontent.com"
}

# Immutable tags, scan on push and keep-the-last-N, from the shared module.
module "repository" {
  source = "../ecr"

  repository_name = local.repository_name
  max_image_count = var.max_image_count
}

# Only this repository's main branch can use the role. Pull request builds cannot.
data "aws_iam_policy_document" "trust" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [local.oidc_provider_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    # This organisation puts the owner and repository IDs in the login subject, so accept both forms.
    # The repository ID is not known when the Terraform pull request is made, so it is a wildcard.
    # Only one repository can have this name in the organisation.
    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values = [
        "repo:${var.github_org}/${local.github_repo}:ref:refs/heads/main",
        "repo:${var.github_org}@${var.github_org_id}/${local.github_repo}@*:ref:refs/heads/main"
      ]
    }
  }
}

resource "aws_iam_role" "publish" {
  name                 = local.role_name
  assume_role_policy   = data.aws_iam_policy_document.trust.json
  permissions_boundary = local.boundary_arn
  tags                 = var.default_tags
}

# Push to this one repository, and nothing else.
data "aws_iam_policy_document" "publish" {
  statement {
    sid       = "LoginToRegistry"
    effect    = "Allow"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid    = "PushToThisRepositoryOnly"
    effect = "Allow"

    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:InitiateLayerUpload",
      "ecr:UploadLayerPart",
      "ecr:CompleteLayerUpload",
      "ecr:PutImage",
      "ecr:DescribeImages",
      "ecr:BatchGetImage",
      "ecr:GetDownloadUrlForLayer"
    ]

    resources = [module.repository.repository_arn]
  }
}

resource "aws_iam_policy" "publish" {
  name        = "${local.role_name}-access"
  description = "Push images to ${local.repository_name} only"
  policy      = data.aws_iam_policy_document.publish.json
  tags        = var.default_tags
}

resource "aws_iam_role_policy_attachment" "publish" {
  role       = aws_iam_role.publish.name
  policy_arn = aws_iam_policy.publish.arn
}
