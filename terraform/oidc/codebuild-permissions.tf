locals {
  codebuild_role_arn    = "arn:aws:iam::673664038538:role/linkly-platform-codebuild-bootstrap"
  codebuild_project_arn = "arn:aws:codebuild:eu-west-2:673664038538:project/linkly-platform-bootstrap"
  codebuild_log_arn     = "arn:aws:logs:eu-west-2:673664038538:log-group:/aws/codebuild/linkly-platform-bootstrap"
  codebuild_sg_arn      = "arn:aws:ec2:eu-west-2:673664038538:security-group/*"

  codebuild_teardown_role_arn    = "arn:aws:iam::673664038538:role/linkly-platform-codebuild-teardown"
  codebuild_teardown_project_arn = "arn:aws:codebuild:eu-west-2:673664038538:project/linkly-platform-teardown"
  codebuild_teardown_log_arn     = "arn:aws:logs:eu-west-2:673664038538:log-group:/aws/codebuild/linkly-platform-teardown"

  codebuild_project_arns = [
    local.codebuild_project_arn,
    local.codebuild_teardown_project_arn
  ]

  codebuild_role_arns = [
    local.codebuild_role_arn,
    local.codebuild_teardown_role_arn
  ]

  codebuild_log_arns = [
    local.codebuild_log_arn,
    "${local.codebuild_log_arn}:*",
    local.codebuild_teardown_log_arn,
    "${local.codebuild_teardown_log_arn}:*"
  ]

  codebuild_discovery = [
    {
      Sid      = "CodeBuildDiscovery"
      Effect   = "Allow"
      Action   = "codebuild:BatchGetProjects"
      Resource = local.codebuild_project_arns
    },
    {
      Sid      = "LogGroupDiscovery"
      Effect   = "Allow"
      Action   = "logs:DescribeLogGroups"
      Resource = "*"
    },
    {
      Sid    = "CodeBuildLogDiscovery"
      Effect = "Allow"
      Action = [
        "logs:ListTagsForResource",
        "logs:ListTagsLogGroup"
      ]
      Resource = local.codebuild_log_arns
    }
  ]

  codebuild_deletion = [
    {
      Sid      = "DeleteCodeBuildProject"
      Effect   = "Allow"
      Action   = "codebuild:DeleteProject"
      Resource = local.codebuild_project_arns
    },
    {
      Sid      = "DeleteCodeBuildLogs"
      Effect   = "Allow"
      Action   = "logs:DeleteLogGroup"
      Resource = local.codebuild_log_arns
    },
    {
      Sid      = "DeleteCodeBuildInlinePolicy"
      Effect   = "Allow"
      Action   = "iam:DeleteRolePolicy"
      Resource = local.codebuild_role_arns
    },
    {
      Sid    = "DeleteCodeBuildSecurityGroup"
      Effect = "Allow"
      Action = [
        "ec2:DeleteSecurityGroup",
        "ec2:RevokeSecurityGroupEgress"
      ]
      Resource = local.codebuild_sg_arn
      Condition = {
        StringEquals = {
          "ec2:ResourceTag/Name" = "linkly-platform-codebuild-bootstrap"
        }
      }
    },
    {
      Sid      = "RemoveCodeBuildClusterAccess"
      Effect   = "Allow"
      Action   = "ec2:RevokeSecurityGroupIngress"
      Resource = local.codebuild_sg_arn
      Condition = {
        StringEquals = {
          "ec2:ResourceTag/kubernetes.io/cluster/linkly-platform" = "owned"
        }
      }
    }
  ]
}

resource "aws_iam_policy" "codebuild_apply" {
  name        = "team-charlie-terraform-apply-codebuild"
  description = "Manage the private CodeBuild Kubernetes bootstrap project"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      local.codebuild_discovery,
      local.codebuild_deletion,
      [
        {
          Sid    = "ManageTeardownProject"
          Effect = "Allow"
          Action = [
            "codebuild:CreateProject",
            "codebuild:UpdateProject"
          ]
          Resource = local.codebuild_teardown_project_arn
        },
        {
          Sid    = "ManageCodeBuildProject"
          Effect = "Allow"
          Action = [
            "codebuild:CreateProject",
            "codebuild:UpdateProject",
            "codebuild:StartBuild",
            "codebuild:StopBuild",
            "codebuild:BatchGetBuilds"
          ]
          Resource = local.codebuild_project_arn
        },
        {
          Sid    = "ManageCodeBuildLogs"
          Effect = "Allow"
          Action = [
            "logs:CreateLogGroup",
            "logs:PutRetentionPolicy",
            "logs:TagResource",
            "logs:UntagResource",
            "logs:TagLogGroup",
            "logs:UntagLogGroup"
          ]
          Resource = local.codebuild_log_arns
        },
        {
          Sid    = "ManageCodeBuildInlinePolicy"
          Effect = "Allow"
          Action = [
            "iam:GetRolePolicy",
            "iam:PutRolePolicy"
          ]
          Resource = local.codebuild_role_arns
        },
        {
          Sid      = "PassCodeBuildRole"
          Effect   = "Allow"
          Action   = "iam:PassRole"
          Resource = local.codebuild_role_arns
          Condition = {
            StringEquals = {
              "iam:PassedToService" = "codebuild.amazonaws.com"
            }
          }
        },
        {
          Sid    = "CreateCodeBuildSecurityGroup"
          Effect = "Allow"
          Action = "ec2:CreateSecurityGroup"
          Resource = [
            local.codebuild_sg_arn,
            "arn:aws:ec2:eu-west-2:673664038538:vpc/*"
          ]
        },
        {
          Sid      = "ConfigureCodeBuildEgress"
          Effect   = "Allow"
          Action   = "ec2:AuthorizeSecurityGroupEgress"
          Resource = local.codebuild_sg_arn
          Condition = {
            StringEquals = {
              "ec2:ResourceTag/Name" = "linkly-platform-codebuild-bootstrap"
            }
          }
        },
        {
          Sid      = "ConfigureCodeBuildClusterAccess"
          Effect   = "Allow"
          Action   = "ec2:AuthorizeSecurityGroupIngress"
          Resource = local.codebuild_sg_arn
          Condition = {
            StringEquals = {
              "ec2:ResourceTag/kubernetes.io/cluster/linkly-platform" = "owned"
            }
          }
        },
        {
          Sid      = "CreateTaggedCodeBuildIngressRule"
          Effect   = "Allow"
          Action   = "ec2:AuthorizeSecurityGroupIngress"
          Resource = "arn:aws:ec2:eu-west-2:673664038538:security-group-rule/*"
          Condition = {
            StringEquals = {
              "aws:RequestTag/Name" = "linkly-platform-codebuild-bootstrap"
            }
          }
        }
      ]
    )
  })
}

resource "aws_iam_role_policy_attachment" "codebuild_apply" {
  role       = aws_iam_role.terraform_apply.name
  policy_arn = aws_iam_policy.codebuild_apply.arn
}
