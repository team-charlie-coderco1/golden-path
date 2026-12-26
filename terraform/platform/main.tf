# Re-plan after the first apply stopped on service-linked role permissions.
module "vpc" {
  source               = "../modules/vpc"
  vpc_name             = var.vpc_name
  vpc_cidr             = var.vpc_cidr
  aws_region           = var.aws_region
  availability_zones   = var.availability_zones
  public_subnet_cidrs  = var.public_subnet_cidrs
  private_subnet_cidrs = var.private_subnet_cidrs
}

module "iam" {
  source       = "../modules/iam"
  cluster_name = var.cluster_name
}

module "eks" {
  source               = "../modules/eks"
  cluster_name         = var.cluster_name
  cluster_version      = var.cluster_version
  cluster_role_arn     = module.iam.eks_cluster_role_arn
  public_access_cidrs  = var.public_access_cidrs
  private_subnet_ids   = module.vpc.private_subnet_ids
  node_role_arn        = module.iam.eks_node_group_role_arn
  instance_types       = var.instance_types
  capacity_type        = var.capacity_type
  desired_size         = var.desired_size
  max_size             = var.max_size
  min_size             = var.min_size
  max_unavailable      = var.max_unavailable
  default_tags         = var.default_tags
  admin_principal_arns = var.admin_principal_arns
}

module "pod_identity" {
  source          = "../modules/pod-identity"
  cluster_name    = var.cluster_name
  role_name       = var.pod_identity_role_name
  namespace       = var.pod_identity_namespace
  service_account = var.pod_identity_service_account
  eks_cluster_arn = module.eks.eks_cluster_arn

  permissions_boundary_arn = null
}

data "aws_iam_policy_document" "cert_manager_dns" {
  statement {
    sid       = "ChangeChallengeRecords"
    actions   = ["route53:ChangeResourceRecordSets", "route53:ListResourceRecordSets"]
    resources = ["arn:aws:route53:::hostedzone/${var.route53_zone_id}"]

    # Hardening: only TXT records (the _acme-challenge ones). If a challenge
    # fails with AccessDenied, remove this condition first.
    condition {
      test     = "ForAllValues:StringEquals"
      variable = "route53:ChangeResourceRecordSetsRecordTypes"
      values   = ["TXT"]
    }
  }

  statement {
    sid       = "WaitForChange"
    actions   = ["route53:GetChange"]
    resources = ["arn:aws:route53:::change/*"]
  }
}

module "pod_identity_cert_manager" {
  source             = "../modules/pod-identity"
  cluster_name       = var.cluster_name
  role_name          = "linkly-platform-cert-manager-role"
  namespace          = "cert-manager"
  service_account    = "cert-manager"
  eks_cluster_arn    = module.eks.eks_cluster_arn
  default_tags       = var.default_tags
  inline_policy_json = data.aws_iam_policy_document.cert_manager_dns.json

  permissions_boundary_arn = null
}

data "aws_iam_policy_document" "external_dns" {
  statement {
    sid       = "ChangeRecords"
    actions   = ["route53:ChangeResourceRecordSets"]
    resources = ["arn:aws:route53:::hostedzone/${var.route53_zone_id}"]

    condition {
      test     = "ForAllValues:StringEquals"
      variable = "route53:ChangeResourceRecordSetsRecordTypes"
      values   = ["A", "AAAA", "CNAME", "TXT"]
    }
  }

  statement {
    sid       = "ReadZones"
    actions   = ["route53:ListHostedZones", "route53:ListResourceRecordSets", "route53:ListTagsForResource"]
    resources = ["*"]
  }
}

module "pod_identity_external_dns" {
  source             = "../modules/pod-identity"
  cluster_name       = var.cluster_name
  role_name          = "linkly-platform-external-dns-role"
  namespace          = "external-dns"
  service_account    = "external-dns"
  eks_cluster_arn    = module.eks.eks_cluster_arn
  default_tags       = var.default_tags
  inline_policy_json = data.aws_iam_policy_document.external_dns.json

  permissions_boundary_arn = null
}