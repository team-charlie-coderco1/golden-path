data "aws_caller_identity" "service_boundary" {}

data "aws_partition" "service_boundary" {}

resource "aws_iam_policy" "service_boundary" {
  name        = "linkly-service-permissions-boundary"
  description = "Restricts service workload roles to scoped S3 and SQS access"

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Sid    = "ServiceBucketAccess"
        Effect = "Allow"

        Action = [
          "s3:ListBucket",
          "s3:GetBucketLocation"
        ]

        Resource = "arn:${data.aws_partition.service_boundary.partition}:s3:::linkly-svc-*"
      },
      {
        Sid    = "ServiceObjectAccess"
        Effect = "Allow"

        Action = [
          "s3:GetObject",
          "s3:PutObject"
        ]

        Resource = "arn:${data.aws_partition.service_boundary.partition}:s3:::linkly-svc-*/*"
      },
      {
        Sid    = "ServiceQueueAccess"
        Effect = "Allow"

        Action = [
          "sqs:SendMessage",
          "sqs:ReceiveMessage",
          "sqs:DeleteMessage",
          "sqs:ChangeMessageVisibility",
          "sqs:GetQueueAttributes",
          "sqs:GetQueueUrl"
        ]

        Resource = "arn:${data.aws_partition.service_boundary.partition}:sqs:eu-west-2:${data.aws_caller_identity.service_boundary.account_id}:linkly-svc-*"
      },
      {
        Sid      = "ServiceImageLogin"
        Effect   = "Allow"
        Action   = ["ecr:GetAuthorizationToken"]
        Resource = "*"
      },
      {
        Sid    = "ServiceImagePush"
        Effect = "Allow"

        Action = [
          "ecr:BatchCheckLayerAvailability",
          "ecr:InitiateLayerUpload",
          "ecr:UploadLayerPart",
          "ecr:CompleteLayerUpload",
          "ecr:PutImage",
          "ecr:DescribeImages",
          "ecr:BatchGetImage",
          "ecr:GetDownloadUrlForLayer"
        ]

        Resource = "arn:${data.aws_partition.service_boundary.partition}:ecr:eu-west-2:${data.aws_caller_identity.service_boundary.account_id}:repository/linkly-svc-*"
      }
    ]
  })
}

output "service_permissions_boundary_arn" {
  description = "Permissions boundary ARN for service workload roles"
  value       = aws_iam_policy.service_boundary.arn
}

locals {
  service_role_arn = "arn:${data.aws_partition.service_boundary.partition}:iam::${data.aws_caller_identity.service_boundary.account_id}:role/linkly-svc-*"
}

resource "aws_iam_policy" "apply_service_guardrails" {
  name        = "team-charlie-terraform-apply-service-guardrails"
  description = "Restricts Terraform service role creation and protects the permissions boundary"

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Sid    = "CreateBoundedServiceRoles"
        Effect = "Allow"

        Action = [
          "iam:CreateRole",
          "iam:PutRolePermissionsBoundary"
        ]

        Resource = local.service_role_arn

        Condition = {
          ArnEquals = {
            "iam:PermissionsBoundary" = aws_iam_policy.service_boundary.arn
          }
        }
      },
      {
        Sid    = "DenyServiceBoundaryReplacement"
        Effect = "Deny"
        Action = "iam:PutRolePermissionsBoundary"

        Resource = local.service_role_arn

        Condition = {
          ArnNotEquals = {
            "iam:PermissionsBoundary" = aws_iam_policy.service_boundary.arn
          }
        }
      },
      {
        Sid      = "DenyServiceBoundaryRemoval"
        Effect   = "Deny"
        Action   = "iam:DeleteRolePermissionsBoundary"
        Resource = local.service_role_arn
      },
      {
        Sid    = "ProtectServiceBoundaryPolicy"
        Effect = "Deny"

        Action = [
          "iam:DeletePolicy",
          "iam:CreatePolicyVersion",
          "iam:DeletePolicyVersion",
          "iam:SetDefaultPolicyVersion",
          "iam:TagPolicy",
          "iam:UntagPolicy"
        ]

        Resource = aws_iam_policy.service_boundary.arn
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "apply_service_guardrails" {
  role       = aws_iam_role.terraform_apply.name
  policy_arn = aws_iam_policy.apply_service_guardrails.arn
}
