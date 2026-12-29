# What the pipeline's apply role needs to build a service stack (a bucket, a queue, an image
# repository), for names that start with linkly-svc- ONLY.
#
# Why this exists: the roles and policies the stacks create are named linkly-svc-*, and until
# now the apply role could not create or read them. A plan worked, but an apply would be refused.
#
# What keeps this safe:
# - A role can only be created with the service permissions boundary (the guardrail policy).
#   So a service role can never do more than the boundary allows, whatever policy is attached.
# - The boundary and its policy cannot be changed or removed by the pipeline (the guardrail policy).
# - Policies can only be attached if they are linkly-svc-* policies. Not AdministratorAccess.
#
# Applied by a person from a saved plan that a second person has read.

locals {
  service_policy_arn = "arn:${data.aws_partition.service_boundary.partition}:iam::${data.aws_caller_identity.service_boundary.account_id}:policy/linkly-svc-*"
  service_repo_arn   = "arn:${data.aws_partition.service_boundary.partition}:ecr:eu-west-2:${data.aws_caller_identity.service_boundary.account_id}:repository/linkly-svc-*"
}

resource "aws_iam_policy" "apply_service_stacks" {
  name        = "team-charlie-terraform-apply-service-stacks"
  description = "Lets the pipeline build service stacks (roles, policies, image repositories) named linkly-svc-*"

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Sid    = "ServiceRoleManagement"
        Effect = "Allow"

        Action = [
          "iam:GetRole",
          "iam:DeleteRole",
          "iam:UpdateRole",
          "iam:UpdateAssumeRolePolicy",
          "iam:ListRolePolicies",
          "iam:ListAttachedRolePolicies",
          "iam:ListInstanceProfilesForRole",
          "iam:ListRoleTags",
          "iam:TagRole",
          "iam:UntagRole"
        ]

        Resource = local.service_role_arn
      },
      {
        Sid    = "ServicePolicyManagement"
        Effect = "Allow"

        Action = [
          "iam:CreatePolicy",
          "iam:GetPolicy",
          "iam:GetPolicyVersion",
          "iam:ListPolicyVersions",
          "iam:CreatePolicyVersion",
          "iam:DeletePolicyVersion",
          "iam:DeletePolicy",
          "iam:TagPolicy",
          "iam:UntagPolicy",
          "iam:ListPolicyTags"
        ]

        Resource = local.service_policy_arn
      },
      {
        Sid    = "ServicePolicyAttachment"
        Effect = "Allow"

        Action = [
          "iam:AttachRolePolicy",
          "iam:DetachRolePolicy"
        ]

        Resource = local.service_role_arn

        Condition = {
          ArnLike = {
            "iam:PolicyARN" = local.service_policy_arn
          }
        }
      },
      {
        Sid      = "PassServiceRoleToPods"
        Effect   = "Allow"
        Action   = "iam:PassRole"
        Resource = local.service_role_arn

        Condition = {
          StringEquals = {
            "iam:PassedToService" = "pods.eks.amazonaws.com"
          }
        }
      },
      {
        Sid    = "ServiceImageRepositories"
        Effect = "Allow"

        Action = [
          "ecr:CreateRepository",
          "ecr:DeleteRepository",
          "ecr:DescribeRepositories",
          "ecr:ListTagsForResource",
          "ecr:TagResource",
          "ecr:UntagResource",
          "ecr:PutImageScanningConfiguration",
          "ecr:PutImageTagMutability",
          "ecr:PutLifecyclePolicy",
          "ecr:GetLifecyclePolicy",
          "ecr:DeleteLifecyclePolicy"
        ]

        Resource = local.service_repo_arn

        Condition = {
          StringEquals = {
            "aws:RequestedRegion" = "eu-west-2"
          }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "apply_service_stacks" {
  role       = aws_iam_role.terraform_apply.name
  policy_arn = aws_iam_policy.apply_service_stacks.arn
}
