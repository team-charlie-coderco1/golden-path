resource "aws_iam_role" "codebuild_bootstrap" {
  name = "linkly-platform-codebuild-bootstrap"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Service = "codebuild.amazonaws.com"
        }
        Action = "sts:AssumeRole"
        Condition = {
          StringEquals = {
            "aws:SourceAccount" = "673664038538"
          }
          ArnEquals = {
            "aws:SourceArn" = "arn:aws:codebuild:eu-west-2:673664038538:project/linkly-platform-bootstrap"
          }
        }
      }
    ]
  })
}

resource "aws_security_group" "codebuild_bootstrap" {
  name        = "linkly-platform-codebuild-bootstrap"
  description = "Private CodeBuild access for Kubernetes bootstrap"
  vpc_id      = module.vpc.vpc_id

  egress {
    description = "HTTPS access to EKS, AWS APIs and GitHub"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "linkly-platform-codebuild-bootstrap"
  }
}

resource "aws_vpc_security_group_ingress_rule" "codebuild_eks" {
  security_group_id            = module.eks.cluster_security_group_id
  referenced_security_group_id = aws_security_group.codebuild_bootstrap.id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  description                  = "Allow CodeBuild to access the private EKS API"

  tags = {
    Name = "linkly-platform-codebuild-bootstrap"
  }
}

locals {
  codebuild_subnet_arns = [
    for subnet_id in module.vpc.private_subnet_ids :
    "arn:aws:ec2:eu-west-2:673664038538:subnet/${subnet_id}"
  ]
}

resource "aws_cloudwatch_log_group" "codebuild_bootstrap" {
  name              = "/aws/codebuild/linkly-platform-bootstrap"
  retention_in_days = 7
}

resource "aws_iam_role_policy" "codebuild_bootstrap" {
  name = "linkly-platform-codebuild-bootstrap"
  role = aws_iam_role.codebuild_bootstrap.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "DescribePlatformCluster"
        Effect   = "Allow"
        Action   = "eks:DescribeCluster"
        Resource = module.eks.eks_cluster_arn
      },
      {
        Sid      = "ReadGitOpsDeployKey"
        Effect   = "Allow"
        Action   = "ssm:GetParameter"
        Resource = "arn:aws:ssm:eu-west-2:673664038538:parameter/golden-path/argocd/gitops-deploy-key"
      },
      {
        Sid    = "WriteBuildLogs"
        Effect = "Allow"
        Action = [
          "logs:CreateLogStream",
          "logs:PutLogEvents"
        ]
        Resource = "${aws_cloudwatch_log_group.codebuild_bootstrap.arn}:*"
      },
      {
        Sid    = "NetworkDiscovery"
        Effect = "Allow"
        Action = [
          "ec2:DescribeDhcpOptions",
          "ec2:DescribeNetworkInterfaces",
          "ec2:DescribeSecurityGroups",
          "ec2:DescribeSubnets",
          "ec2:DescribeVpcs"
        ]
        Resource = "*"
        Condition = {
          StringEquals = {
            "aws:RequestedRegion" = "eu-west-2"
          }
        }
      },
      {
        Sid    = "CreateNetworkInterfaces"
        Effect = "Allow"
        Action = "ec2:CreateNetworkInterface"
        Resource = concat(
          local.codebuild_subnet_arns,
          [
            aws_security_group.codebuild_bootstrap.arn,
            "arn:aws:ec2:eu-west-2:673664038538:network-interface/*"
          ]
        )
      },
      {
        Sid      = "DeleteNetworkInterfaces"
        Effect   = "Allow"
        Action   = "ec2:DeleteNetworkInterface"
        Resource = "arn:aws:ec2:eu-west-2:673664038538:network-interface/*"
        Condition = {
          ArnEqualsIfExists = {
            "ec2:Subnet" = local.codebuild_subnet_arns
          }
        }
      },
      {
        Sid      = "CodeBuildNetworkInterfacePermission"
        Effect   = "Allow"
        Action   = "ec2:CreateNetworkInterfacePermission"
        Resource = "arn:aws:ec2:eu-west-2:673664038538:network-interface/*"
        Condition = {
          StringEquals = {
            "ec2:AuthorizedService" = "codebuild.amazonaws.com"
          }
          ArnEquals = {
            "ec2:Subnet" = local.codebuild_subnet_arns
          }
        }
      }
    ]
  })
}

resource "aws_eks_access_entry" "codebuild_bootstrap" {
  cluster_name  = module.eks.eks_cluster_name
  principal_arn = aws_iam_role.codebuild_bootstrap.arn
  type          = "STANDARD"
}

resource "aws_eks_access_policy_association" "codebuild_bootstrap" {
  cluster_name  = module.eks.eks_cluster_name
  principal_arn = aws_eks_access_entry.codebuild_bootstrap.principal_arn
  policy_arn    = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"

  access_scope {
    type = "cluster"
  }
}

resource "aws_codebuild_project" "bootstrap" {
  name                   = "linkly-platform-bootstrap"
  description            = "Bootstrap Kubernetes and Argo CD after platform provisioning"
  service_role           = aws_iam_role.codebuild_bootstrap.arn
  build_timeout          = 35
  queued_timeout         = 5
  concurrent_build_limit = 1

  artifacts {
    type = "NO_ARTIFACTS"
  }

  environment {
    compute_type    = "BUILD_GENERAL1_SMALL"
    image           = "aws/codebuild/standard:7.0"
    type            = "LINUX_CONTAINER"
    privileged_mode = false

    environment_variable {
      name  = "CLUSTER_VERSION"
      value = var.cluster_version
    }
  }

  vpc_config {
    vpc_id             = module.vpc.vpc_id
    subnets            = module.vpc.private_subnet_ids
    security_group_ids = [aws_security_group.codebuild_bootstrap.id]
  }

  logs_config {
    cloudwatch_logs {
      status     = "ENABLED"
      group_name = aws_cloudwatch_log_group.codebuild_bootstrap.name
    }
  }

  source {
    type = "NO_SOURCE"

    buildspec = yamlencode({
      version = "0.2"

      env = {
        shell = "bash"
      }

      phases = {
        build = {
          commands = [
            "bash <<'BOOTSTRAP'\n${file("${path.module}/../../scripts/bootstrap-argocd.sh")}\nBOOTSTRAP"
          ]
        }
      }
    })
  }

  depends_on = [
    aws_iam_role_policy.codebuild_bootstrap,
    aws_eks_access_policy_association.codebuild_bootstrap,
    aws_vpc_security_group_ingress_rule.codebuild_eks
  ]
}
