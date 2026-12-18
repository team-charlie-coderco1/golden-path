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
} # retry 2 after oidc fix

# Trigger platform rebuild for 18 December live verification.
