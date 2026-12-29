locals {
  ebs_csi_role_arn = "arn:aws:iam::673664038538:role/linkly-platform-ebs-csi-role"

  platform_role_arns = [
    "arn:aws:iam::673664038538:role/linkly-platform-eks-cluster-role",
    "arn:aws:iam::673664038538:role/linkly-platform-eks-node-role",
    "arn:aws:iam::673664038538:role/linkly-platform-role",
    "arn:aws:iam::673664038538:role/linkly-platform-cert-manager-role",
    "arn:aws:iam::673664038538:role/linkly-platform-external-dns-role",
  ]

  platform_cluster_arn = "arn:aws:eks:eu-west-2:673664038538:cluster/linkly-platform"
}

resource "aws_iam_role_policy" "apply_provisioning" {
  name = "team-charlie-terraform-apply-provisioning"
  role = aws_iam_role.terraform_apply.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ReadGitOpsDeployKey"
        Effect   = "Allow"
        Action   = "ssm:GetParameter"
        Resource = "arn:aws:ssm:eu-west-2:673664038538:parameter/golden-path/argocd/gitops-deploy-key"
      },
      {
        Sid    = "ServiceBucketManagement"
        Effect = "Allow"
        Action = [
          "s3:CreateBucket",
          "s3:DeleteBucket",
          "s3:ListBucket",
          "s3:GetBucketLocation",
          "s3:GetBucketTagging",
          "s3:PutBucketTagging",
          "s3:GetBucketPublicAccessBlock",
          "s3:PutBucketPublicAccessBlock",
          "s3:GetEncryptionConfiguration",
          "s3:PutEncryptionConfiguration",
          "s3:GetBucketVersioning",
          "s3:GetBucketAcl",
          "s3:GetBucketPolicy",
          "s3:GetBucketPolicyStatus",
          "s3:GetBucketOwnershipControls",
          "s3:GetBucketObjectLockConfiguration",
          "s3:GetBucketCORS",
          "s3:GetBucketWebsite",
          "s3:GetLifecycleConfiguration",
          "s3:GetReplicationConfiguration",
          "s3:GetBucketLogging",
          "s3:GetAccelerateConfiguration",
          "s3:GetBucketRequestPayment"
        ]
        Resource = "arn:aws:s3:::linkly-svc-*"
        Condition = {
          StringEquals = {
            "aws:RequestedRegion" = "eu-west-2"
          }
        }
      },
      {
        Sid      = "EC2Discovery"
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
        Sid    = "ServiceQueueManagement"
        Effect = "Allow"
        Action = [
          "sqs:CreateQueue",
          "sqs:DeleteQueue",
          "sqs:GetQueueAttributes",
          "sqs:GetQueueUrl",
          "sqs:SetQueueAttributes",
          "sqs:ListQueueTags",
          "sqs:TagQueue",
          "sqs:UntagQueue"
        ]
        Resource = "arn:aws:sqs:eu-west-2:673664038538:linkly-svc-*"
        Condition = {
          StringEquals = {
            "aws:RequestedRegion" = "eu-west-2"
          }
        }
      },
      {
        Sid    = "NetworkProvisioning"
        Effect = "Allow"
        Action = [
          "ec2:CreateVpc",
          "ec2:DeleteVpc",
          "ec2:ModifyVpcAttribute",
          "ec2:CreateSubnet",
          "ec2:DeleteSubnet",
          "ec2:ModifySubnetAttribute",
          "ec2:CreateInternetGateway",
          "ec2:DeleteInternetGateway",
          "ec2:AttachInternetGateway",
          "ec2:DetachInternetGateway",
          "ec2:CreateRouteTable",
          "ec2:DeleteRouteTable",
          "ec2:AssociateRouteTable",
          "ec2:DisassociateRouteTable",
          "ec2:ReplaceRouteTableAssociation",
          "ec2:CreateRoute",
          "ec2:ReplaceRoute",
          "ec2:DeleteRoute",
          "ec2:CreateNatGateway",
          "ec2:DeleteNatGateway",
          "ec2:AssociateNatGatewayAddress",
          "ec2:DisassociateNatGatewayAddress",
          "ec2:AllocateAddress",
          "ec2:ReleaseAddress",
          "ec2:CreateTags",
          "ec2:DeleteTags"
        ]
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
          "eks:DescribeClusterVersions",
          "eks:DescribeAddonVersions",
          "eks:DescribeAddonConfiguration",
          "eks:ListClusters",
          "eks:ListAccessPolicies"
        ]
        Resource = "*"
        Condition = {
          StringEquals = {
            "aws:RequestedRegion" = "eu-west-2"
          }
        }
      },
      {
        Sid    = "EKSProvisioning"
        Effect = "Allow"
        Action = [
          "eks:CreateCluster",
          "eks:DescribeCluster",
          "eks:UpdateClusterConfig",
          "eks:UpdateClusterVersion",
          "eks:DeleteCluster",
          "eks:DescribeUpdate",
          "eks:ListUpdates",
          "eks:CreateNodegroup",
          "eks:DescribeNodegroup",
          "eks:UpdateNodegroupConfig",
          "eks:UpdateNodegroupVersion",
          "eks:DeleteNodegroup",
          "eks:ListNodegroups",
          "eks:CreateAddon",
          "eks:DescribeAddon",
          "eks:UpdateAddon",
          "eks:DeleteAddon",
          "eks:ListAddons",
          "eks:CreateAccessEntry",
          "eks:DescribeAccessEntry",
          "eks:UpdateAccessEntry",
          "eks:DeleteAccessEntry",
          "eks:ListAccessEntries",
          "eks:AssociateAccessPolicy",
          "eks:DisassociateAccessPolicy",
          "eks:ListAssociatedAccessPolicies",
          "eks:CreatePodIdentityAssociation",
          "eks:DescribePodIdentityAssociation",
          "eks:UpdatePodIdentityAssociation",
          "eks:DeletePodIdentityAssociation",
          "eks:ListPodIdentityAssociations",
          "eks:TagResource",
          "eks:UntagResource",
          "eks:ListTagsForResource"
        ]
        Resource = [
          local.platform_cluster_arn,
          "arn:aws:eks:eu-west-2:673664038538:nodegroup/linkly-platform/*",
          "arn:aws:eks:eu-west-2:673664038538:addon/linkly-platform/*",
          "arn:aws:eks:eu-west-2:673664038538:access-entry/linkly-platform/*",
          "arn:aws:eks:eu-west-2:673664038538:podidentityassociation/linkly-platform/*"
        ]
      },
      {
        Sid    = "PlatformRoleManagement"
        Effect = "Allow"
        Action = [
          "iam:CreateRole",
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
        Resource = concat(local.platform_role_arns, [local.ebs_csi_role_arn], local.codebuild_role_arns)
      },
      {
        Sid    = "ApprovedPolicyAttachments"
        Effect = "Allow"
        Action = [
          "iam:AttachRolePolicy",
          "iam:DetachRolePolicy"
        ]
        Resource = local.platform_role_arns
        Condition = {
          ArnEquals = {
            "iam:PolicyARN" = [
              "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy",
              "arn:aws:iam::aws:policy/AmazonEKSWorkerNodePolicy",
              "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryPullOnly",
              "arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy"
            ]
          }
        }
      },
      {
        Sid    = "EBSCSIPolicyAttachment"
        Effect = "Allow"
        Action = [
          "iam:AttachRolePolicy",
          "iam:DetachRolePolicy"
        ]
        Resource = local.ebs_csi_role_arn
        Condition = {
          ArnEquals = {
            "iam:PolicyARN" = "arn:aws:iam::aws:policy/AmazonEBSCSIDriverPolicyV2"
          }
        }
      },
      {
        Sid      = "PassEBSCSIRole"
        Effect   = "Allow"
        Action   = "iam:PassRole"
        Resource = local.ebs_csi_role_arn
        Condition = {
          StringEquals = {
            "iam:PassedToService" = "pods.eks.amazonaws.com"
          }
        }
      },
      {
        Sid      = "PassClusterRole"
        Effect   = "Allow"
        Action   = "iam:PassRole"
        Resource = local.platform_role_arns[0]
        Condition = {
          StringEquals = {
            "iam:PassedToService" = "eks.amazonaws.com"
          }
        }
      },
      {
        Sid      = "PassNodeRole"
        Effect   = "Allow"
        Action   = "iam:PassRole"
        Resource = local.platform_role_arns[1]
        Condition = {
          StringEquals = {
            "iam:PassedToService" = [
              "eks.amazonaws.com",
              "ec2.amazonaws.com"
            ]
          }
        }
      },
      {
        Sid      = "PassPodIdentityRole"
        Effect   = "Allow"
        Action   = "iam:PassRole"
        Resource = local.platform_role_arns[2]
        Condition = {
          StringEquals = {
            "iam:PassedToService" = "pods.eks.amazonaws.com"
          }
        }
      },
      {
        # Added for cert-manager (DNS-01 challenge through Route 53).
        Sid      = "PassCertManagerRole"
        Effect   = "Allow"
        Action   = "iam:PassRole"
        Resource = local.platform_role_arns[3]
        Condition = {
          StringEquals = {
            "iam:PassedToService" = "pods.eks.amazonaws.com"
          }
        }
      },
      {
        # Added for cert-manager: the one inline policy on that one role.
        Sid    = "CertManagerInlinePolicy"
        Effect = "Allow"
        Action = [
          "iam:PutRolePolicy",
          "iam:GetRolePolicy",
          "iam:DeleteRolePolicy"
        ]
        Resource = local.platform_role_arns[3]
      },
      {
        # Added for ExternalDNS (creates the DNS records for the load balancer).
        Sid      = "PassExternalDNSRole"
        Effect   = "Allow"
        Action   = "iam:PassRole"
        Resource = local.platform_role_arns[4]
        Condition = {
          StringEquals = {
            "iam:PassedToService" = "pods.eks.amazonaws.com"
          }
        }
      },
      {
        # Added for ExternalDNS: the one inline policy on that one role.
        Sid    = "ExternalDNSInlinePolicy"
        Effect = "Allow"
        Action = [
          "iam:PutRolePolicy",
          "iam:GetRolePolicy",
          "iam:DeleteRolePolicy"
        ]
        Resource = local.platform_role_arns[4]
      },
      {
        # Changed: allow both ARN forms. If a service-linked role does not exist yet,
        # IAM checks GetRole against the ARN WITHOUT the service path.
        Sid    = "ReadServiceLinkedRoles"
        Effect = "Allow"
        Action = "iam:GetRole"
        Resource = [
          "arn:aws:iam::673664038538:role/aws-service-role/eks-nodegroup.amazonaws.com/AWSServiceRoleForAmazonEKSNodegroup",
          "arn:aws:iam::673664038538:role/AWSServiceRoleForAmazonEKSNodegroup",
          "arn:aws:iam::673664038538:role/AWSServiceRoleForAmazonEKS",
          "arn:aws:iam::673664038538:role/AWSServiceRoleForAutoScaling",
          "arn:aws:iam::673664038538:role/AWSServiceRoleForNATGateway"
        ]
      },
      {
        Sid      = "NATGatewayServiceLinkedRole"
        Effect   = "Allow"
        Action   = "iam:CreateServiceLinkedRole"
        Resource = "arn:aws:iam::673664038538:role/aws-service-role/ec2-nat-gateway.amazonaws.com/AWSServiceRoleForNATGateway"
        Condition = {
          StringEquals = {
            "iam:AWSServiceName" = "ec2-nat-gateway.amazonaws.com"
          }
        }
      },
      {
        # Changed: added autoscaling.amazonaws.com (a guess: managed node groups use it).
        Sid    = "EKSServiceLinkedRoles"
        Effect = "Allow"
        Action = "iam:CreateServiceLinkedRole"
        Resource = [
          "arn:aws:iam::673664038538:role/aws-service-role/eks.amazonaws.com/*",
          "arn:aws:iam::673664038538:role/aws-service-role/eks-nodegroup.amazonaws.com/*",
          "arn:aws:iam::673664038538:role/aws-service-role/autoscaling.amazonaws.com/*"
        ]
        Condition = {
          StringEquals = {
            "iam:AWSServiceName" = [
              "eks.amazonaws.com",
              "eks-nodegroup.amazonaws.com",
              "autoscaling.amazonaws.com"
            ]
          }
        }
      }
    ]
  })
}