locals {
  destroy_state_arn = "${local.bucket_arn}/platform/terraform.tfstate"
  destroy_lock_arn  = "${local.destroy_state_arn}.tflock"

  destroy_role_subjects = {
    "team-charlie-terraform-destroy-plan" = "${local.github_subject}:ref:refs/heads/main"
    "team-charlie-terraform-destroy"      = "${local.github_subject}:environment:destroy-platform"
  }
}

resource "aws_iam_role" "terraform_destroy" {
  for_each = local.destroy_role_subjects

  name = each.key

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
            "token.actions.githubusercontent.com:sub" = each.value
          }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "destroy_state" {
  for_each = aws_iam_role.terraform_destroy

  name = "${each.key}-state"
  role = each.value.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ListPlatformState"
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = local.bucket_arn

        Condition = {
          StringLike = {
            "s3:prefix" = ["platform/*"]
          }
        }
      },
      {
        Sid    = "AccessPlatformState"
        Effect = "Allow"
        Action = each.key == "team-charlie-terraform-destroy" ? [
          "s3:GetObject",
          "s3:PutObject"
        ] : ["s3:GetObject"]

        Resource = local.destroy_state_arn
      },
      {
        Sid    = "ManagePlatformLock"
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:PutObject",
          "s3:DeleteObject"
        ]
        Resource = local.destroy_lock_arn
      },
      {
        Sid    = "PreventStateDeletion"
        Effect = "Deny"
        Action = [
          "s3:DeleteObject",
          "s3:DeleteObjectVersion"
        ]
        Resource = local.destroy_state_arn
      }
    ]
  })
}

output "destroy_plan_role_arn" {
  value = aws_iam_role.terraform_destroy[
    "team-charlie-terraform-destroy-plan"
  ].arn
}

output "destroy_role_arn" {
  value = aws_iam_role.terraform_destroy[
    "team-charlie-terraform-destroy"
  ].arn
}

locals {
  destroy_cluster_arn = "arn:aws:eks:eu-west-2:673664038538:cluster/linkly-platform"

  # New roles go LAST so the earlier positions do not move:
  # [3] cert-manager, [4] ExternalDNS, [5] EBS CSI.
  destroy_platform_role_arns = [
    "arn:aws:iam::673664038538:role/linkly-platform-eks-cluster-role",
    "arn:aws:iam::673664038538:role/linkly-platform-eks-node-role",
    "arn:aws:iam::673664038538:role/linkly-platform-role",
    "arn:aws:iam::673664038538:role/linkly-platform-cert-manager-role",
    "arn:aws:iam::673664038538:role/linkly-platform-external-dns-role",
    "arn:aws:iam::673664038538:role/linkly-platform-ebs-csi-role",
    local.codebuild_role_arn,
    local.codebuild_teardown_role_arn,
  ]
}

resource "aws_iam_role_policy" "destroy_discovery" {
  for_each = aws_iam_role.terraform_destroy

  name = "${each.key}-discovery"
  role = each.value.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(local.codebuild_discovery, [
      {
        Sid      = "NetworkDiscovery"
        Effect   = "Allow"
        Action   = ["ec2:Describe*"]
        Resource = "*"

        Condition = {
          StringEquals = {
            "aws:RequestedRegion" = "eu-west-2"
          }
        }
      },
      {
        Sid    = "EKSDiscovery"
        Effect = "Allow"
        Action = [
          "eks:Describe*",
          "eks:List*"
        ]
        Resource = "*"

        Condition = {
          StringEquals = {
            "aws:RequestedRegion" = "eu-west-2"
          }
        }
      },
      {
        Sid    = "PlatformRoleDiscovery"
        Effect = "Allow"
        Action = [
          "iam:GetRole",
          "iam:GetRolePolicy",
          "iam:ListRolePolicies",
          "iam:ListAttachedRolePolicies",
          "iam:ListInstanceProfilesForRole",
          "iam:ListRoleTags"
        ]
        Resource = local.destroy_platform_role_arns
      },
      {
        Sid    = "ResourceVerification"
        Effect = "Allow"
        Action = [
          "tag:GetResources",
          "elasticloadbalancing:Describe*",
          "autoscaling:Describe*"
        ]
        Resource = "*"

        Condition = {
          StringEquals = {
            "aws:RequestedRegion" = "eu-west-2"
          }
        }
      }
    ])
  })
}

resource "aws_iam_role_policy" "destroy_execution" {
  name = "team-charlie-terraform-destroy-execution"
  role = aws_iam_role.terraform_destroy[
    "team-charlie-terraform-destroy"
  ].name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(local.codebuild_deletion, [
      {
        Sid    = "ExecuteKubernetesTeardown"
        Effect = "Allow"
        Action = [
          "codebuild:StartBuild",
          "codebuild:BatchGetBuilds",
          "codebuild:StopBuild"
        ]
        Resource = local.codebuild_teardown_project_arn
      },
      {
        Sid    = "NetworkDestruction"
        Effect = "Allow"
        Action = [
          "ec2:DeleteVpc",
          "ec2:DeleteSubnet",
          "ec2:DeleteInternetGateway",
          "ec2:DetachInternetGateway",
          "ec2:DeleteRouteTable",
          "ec2:DisassociateRouteTable",
          "ec2:DeleteRoute",
          "ec2:DeleteNatGateway",
          "ec2:DisassociateAddress",
          "ec2:ReleaseAddress"
        ]

        Resource = [
          "arn:aws:ec2:eu-west-2:673664038538:vpc/*",
          "arn:aws:ec2:eu-west-2:673664038538:subnet/*",
          "arn:aws:ec2:eu-west-2:673664038538:internet-gateway/*",
          "arn:aws:ec2:eu-west-2:673664038538:route-table/*",
          "arn:aws:ec2:eu-west-2:673664038538:natgateway/*",
          "arn:aws:ec2:eu-west-2:673664038538:elastic-ip/*"
        ]

        Condition = {
          StringEquals = {
            "aws:RequestedRegion" = "eu-west-2"
          }

          StringLike = {
            "ec2:ResourceTag/Name" = ["linkly", "linkly-*"]
          }
        }
      },
      {
        # Terraform disassociates an Elastic IP before releasing it. The address
        # itself is allowed in NetworkDestruction above (linkly-* only). This
        # covers the network interface it is attached to, which has no Name tag.
        # Found when the destroy run failed with UnauthorizedOperation on
        # ec2:DisassociateAddress (2026-12-18).
        Sid      = "ElasticIPDisassociationInterface"
        Effect   = "Allow"
        Action   = ["ec2:DisassociateAddress"]
        Resource = "arn:aws:ec2:eu-west-2:673664038538:network-interface/*"
        Condition = {
          StringEquals = {
            "aws:RequestedRegion" = "eu-west-2"
          }
        }
      },
      {
        Sid    = "EKSDestruction"
        Effect = "Allow"
        Action = [
          "eks:DeleteCluster",
          "eks:DeleteNodegroup",
          "eks:DeleteAddon",
          "eks:DeleteAccessEntry",
          "eks:DisassociateAccessPolicy",
          "eks:DeletePodIdentityAssociation"
        ]
        Resource = [
          local.destroy_cluster_arn,
          "arn:aws:eks:eu-west-2:673664038538:nodegroup/linkly-platform/*",
          "arn:aws:eks:eu-west-2:673664038538:addon/linkly-platform/*",
          "arn:aws:eks:eu-west-2:673664038538:access-entry/linkly-platform/*",
          "arn:aws:eks:eu-west-2:673664038538:podidentityassociation/linkly-platform/*"
        ]
      },
      {
        Sid    = "PlatformRoleDestruction"
        Effect = "Allow"
        Action = [
          "iam:DeleteRole",
          "iam:DetachRolePolicy"
        ]
        Resource = local.destroy_platform_role_arns
      },
      {
        # Added for cert-manager: delete the one inline policy on that one role.
        Sid      = "CertManagerInlinePolicyDestruction"
        Effect   = "Allow"
        Action   = ["iam:DeleteRolePolicy"]
        Resource = local.destroy_platform_role_arns[3]
      },
      {
        # Added for ExternalDNS: delete the one inline policy on that one role.
        Sid      = "ExternalDNSInlinePolicyDestruction"
        Effect   = "Allow"
        Action   = ["iam:DeleteRolePolicy"]
        Resource = local.destroy_platform_role_arns[4]
      },
      {
        Sid    = "ProtectFoundationalIAM"
        Effect = "Deny"
        Action = [
          "iam:DeleteRole",
          "iam:DetachRolePolicy",
          "iam:DeleteRolePolicy",
          "iam:UpdateAssumeRolePolicy",
          "iam:PutRolePolicy",
          "iam:AttachRolePolicy"
        ]
        Resource = [
          "arn:aws:iam::673664038538:role/team-charlie-terraform-*"
        ]
      },
      {
        Sid    = "ProtectOIDCProvider"
        Effect = "Deny"
        Action = [
          "iam:DeleteOpenIDConnectProvider",
          "iam:RemoveClientIDFromOpenIDConnectProvider",
          "iam:UpdateOpenIDConnectProviderThumbprint"
        ]
        Resource = "*"
      }
    ])
  })
}