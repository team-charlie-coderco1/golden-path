module "service_s3" {
  source      = "../../../modules/service-s3"
  bucket_name = var.bucket_name
}

data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

module "pod_identity" {
  source = "../../../modules/pod-identity"

  cluster_name    = "linkly-platform"
  eks_cluster_arn = "arn:${data.aws_partition.current.partition}:eks:${var.aws_region}:${data.aws_caller_identity.current.account_id}:cluster/linkly-platform"
  namespace       = "prod"
  service_account = "proofaws2-prod"
  role_name       = "linkly-svc-proofaws2-prod-role"

  permissions_boundary_arn = "arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:policy/linkly-service-permissions-boundary"

  named_policy_arns = {
    s3 = module.service_s3.policy_arn
  }

  default_tags = var.default_tags
}
