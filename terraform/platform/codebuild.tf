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

locals {
  codebuild_network_permissions = [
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
      Resource = "*"
      Condition = {
        StringEquals = {
          "aws:RequestedRegion" = "eu-west-2"
        }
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
    Statement = concat([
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
      }
    ], local.codebuild_network_permissions)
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

resource "aws_iam_role" "codebuild_teardown" {
  name = "linkly-platform-codebuild-teardown"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "codebuild.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = {
        StringEquals = {
          "aws:SourceAccount" = "673664038538"
        }
        ArnEquals = {
          "aws:SourceArn" = "arn:aws:codebuild:eu-west-2:673664038538:project/linkly-platform-teardown"
        }
      }
    }]
  })
}

resource "aws_cloudwatch_log_group" "codebuild_teardown" {
  name              = "/aws/codebuild/linkly-platform-teardown"
  retention_in_days = 7
}

resource "aws_iam_role_policy" "codebuild_teardown" {
  name = "linkly-platform-codebuild-teardown"
  role = aws_iam_role.codebuild_teardown.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(local.codebuild_network_permissions, [
      {
        Sid      = "DescribePlatformCluster"
        Effect   = "Allow"
        Action   = "eks:DescribeCluster"
        Resource = module.eks.eks_cluster_arn
      },
      {
        Sid    = "VerifyResourceCleanup"
        Effect = "Allow"
        Action = [
          "ec2:DescribeVolumes",
          "elasticloadbalancing:DescribeLoadBalancers"
        ]
        Resource = "*"
        Condition = {
          StringEquals = {
            "aws:RequestedRegion" = "eu-west-2"
          }
        }
      },
      {
        Sid    = "WriteBuildLogs"
        Effect = "Allow"
        Action = [
          "logs:CreateLogStream",
          "logs:PutLogEvents"
        ]
        Resource = "${aws_cloudwatch_log_group.codebuild_teardown.arn}:*"
      }
    ])
  })
}

resource "aws_eks_access_entry" "codebuild_teardown" {
  cluster_name      = module.eks.eks_cluster_name
  principal_arn     = aws_iam_role.codebuild_teardown.arn
  kubernetes_groups = ["linkly-platform-teardown"]
  type              = "STANDARD"
}

resource "aws_codebuild_project" "teardown" {
  name                   = "linkly-platform-teardown"
  description            = "Remove Kubernetes resources before Terraform destruction"
  service_role           = aws_iam_role.codebuild_teardown.arn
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

    environment_variable {
      name  = "VPC_ID"
      value = module.vpc.vpc_id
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
      group_name = aws_cloudwatch_log_group.codebuild_teardown.name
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
            <<-BUILD
              set -euo pipefail
              umask 077

              echo "Verifying AWS account"

              ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
              [[ "$ACCOUNT" == "673664038538" ]] || exit 1

              echo "Installing kubectl"

              VERSION=$(curl -fsSL --retry 3 "https://dl.k8s.io/release/stable-$CLUSTER_VERSION.txt")
              URL="https://dl.k8s.io/release/$VERSION/bin/linux/amd64/kubectl"

              curl -fsSL --retry 3 "$URL" -o /tmp/kubectl
              CHECKSUM=$(curl -fsSL --retry 3 "$URL.sha256")

              printf '%s  %s\n' "$CHECKSUM" /tmp/kubectl | sha256sum -c -

              chmod 700 /tmp/kubectl
              export PATH="/tmp:$PATH"
              export KUBECONFIG=/tmp/teardown-kubeconfig

              aws eks update-kubeconfig --region eu-west-2 --name linkly-platform

              EXPECTED="arn:aws:eks:eu-west-2:673664038538:cluster/linkly-platform"
              [[ "$(kubectl config current-context)" == "$EXPECTED" ]] || exit 1

              echo "Recording monitoring volumes"

              VOLUMES=$(kubectl get pv -o json | jq -r '
                .items[] |
                select(.spec.storageClassName == "monitoring-gp3") |
                .spec.csi.volumeHandle
              ')

              echo "Checking Argo CD installation"

              RESOURCES=$(kubectl api-resources -o name)

              if grep -Fxq 'applications.argoproj.io' <<< "$RESOURCES"; then
                kubectl delete application.argoproj.io root \
                  -n argocd --ignore-not-found=true --wait=true --timeout=10m
              fi

              if grep -Fxq 'applicationsets.argoproj.io' <<< "$RESOURCES"; then
                kubectl delete applicationset.argoproj.io services \
                  -n argocd --ignore-not-found=true --wait=true --timeout=5m
              fi

              if grep -Fxq 'applications.argoproj.io' <<< "$RESOURCES"; then
                REMAINING=$(kubectl get applications.argoproj.io -n argocd -o name)

                if [[ -n "$REMAINING" ]]; then
                  echo "Argo CD applications remain"
                  echo "$REMAINING"
                  exit 1
                fi
              fi

              echo "Removing remaining monitoring claims"

              kubectl delete pvc \
                monitoring-grafana \
                prometheus-monitoring-kube-prometheus-prometheus-db-prometheus-monitoring-kube-prometheus-prometheus-0 \
                -n monitoring --ignore-not-found=true --wait=true --timeout=5m

              echo "Verifying Kubernetes and AWS cleanup"

              for ATTEMPT in {1..60}; do
                SERVICES=$(kubectl get svc -A -o json |
                  jq '[.items[] | select(.spec.type == "LoadBalancer")] | length')

                CLAIMS=$(kubectl get pvc -A -o json | jq '.items | length')
                PVS=$(kubectl get pv -o json | jq '.items | length')

                CLASSIC=$(aws elb describe-load-balancers \
                  --region eu-west-2 --output json |
                  jq --arg vpc "$VPC_ID" '[.LoadBalancerDescriptions[] | select(.VPCId == $vpc)] | length')

                MODERN=$(aws elbv2 describe-load-balancers \
                  --region eu-west-2 --output json |
                  jq --arg vpc "$VPC_ID" '[.LoadBalancers[] | select(.VpcId == $vpc)] | length')

                DISKS=0

                if [[ -n "$VOLUMES" ]]; then
                  IDS=$(printf '%s\n' "$VOLUMES" | paste -sd, -)

                  DISKS=$(aws ec2 describe-volumes \
                    --region eu-west-2 \
                    --filters "Name=volume-id,Values=$IDS" \
                    --query 'length(Volumes)' --output text)
                fi

                echo "Services=$SERVICES PVCs=$CLAIMS PVs=$PVS ClassicLB=$CLASSIC ModernLB=$MODERN EBS=$DISKS"

                if [[ "$SERVICES:$CLAIMS:$PVS:$CLASSIC:$MODERN:$DISKS" == "0:0:0:0:0:0" ]]; then
                  echo "Kubernetes teardown completed successfully"
                  exit 0
                fi

                echo "Waiting for cleanup, attempt $ATTEMPT"
                sleep 10
              done

              echo "Kubernetes teardown verification timed out"
              exit 1
            BUILD
          ]
        }
      }
    })
  }

  depends_on = [
    aws_iam_role_policy.codebuild_teardown,
    aws_eks_access_entry.codebuild_teardown,
    aws_vpc_security_group_ingress_rule.codebuild_eks
  ]
}
