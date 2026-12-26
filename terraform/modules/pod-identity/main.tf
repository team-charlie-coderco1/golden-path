data "aws_caller_identity" "boundary" {}

data "aws_partition" "boundary" {}

data "aws_iam_policy_document" "pod_identity_trust" {
  statement {
    effect = "Allow"

    actions = [
      "sts:AssumeRole",
      "sts:TagSession"
    ]

    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/eks-cluster-name"
      values   = [var.cluster_name]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/kubernetes-namespace"
      values   = [var.namespace]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/eks-cluster-arn"
      values   = [var.eks_cluster_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/kubernetes-service-account"
      values   = [var.service_account]
    }
  }
}

resource "aws_iam_role" "workload" {
  name               = var.role_name
  assume_role_policy = data.aws_iam_policy_document.pod_identity_trust.json

  tags                 = var.default_tags
  permissions_boundary = var.permissions_boundary_arn

  lifecycle {
    precondition {
      condition = (
        contains([
          "linkly-platform-role",
          "linkly-platform-cert-manager-role",
          "linkly-platform-external-dns-role",
          "linkly-platform-ebs-csi-role"
        ], var.role_name)
        ||
        (
          startswith(var.role_name, "linkly-svc-") &&
          var.permissions_boundary_arn == "arn:${data.aws_partition.boundary.partition}:iam::${data.aws_caller_identity.boundary.account_id}:policy/linkly-service-permissions-boundary"
        )
      )

      error_message = "Service roles must use the linkly-svc- prefix and the approved service permissions boundary."
    }
  }
}

resource "aws_iam_role_policy_attachment" "workload" {
  for_each = toset(var.policy_arns)

  role       = aws_iam_role.workload.name
  policy_arn = each.value
}

resource "aws_eks_pod_identity_association" "workload" {
  cluster_name    = var.cluster_name
  namespace       = var.namespace
  service_account = var.service_account
  role_arn        = aws_iam_role.workload.arn
}

resource "aws_iam_role_policy_attachment" "named_workload" {
  for_each = var.named_policy_arns

  role       = aws_iam_role.workload.name
  policy_arn = each.value
}

resource "aws_iam_role_policy" "inline" {
  count = var.inline_policy_json == null ? 0 : 1

  name   = "${var.role_name}-inline"
  role   = aws_iam_role.workload.name
  policy = var.inline_policy_json
}
