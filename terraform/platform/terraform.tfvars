vpc_name             = "linkly"
vpc_cidr             = "10.0.0.0/16"
aws_region           = "eu-west-2"
availability_zones   = ["eu-west-2a", "eu-west-2b", "eu-west-2c"]
public_subnet_cidrs  = ["10.0.1.0/24", "10.0.2.0/24", "10.0.3.0/24"]
private_subnet_cidrs = ["10.0.101.0/24", "10.0.102.0/24", "10.0.103.0/24"]

cluster_name    = "linkly-platform"
cluster_version = "1.37"
instance_types  = ["t3.medium"]
capacity_type   = "ON_DEMAND"
desired_size    = 2
max_size        = 3
min_size        = 1
max_unavailable = 1

pod_identity_namespace       = "linkly-platform"
pod_identity_role_name       = "linkly-platform-role"
pod_identity_service_account = "linkly-platform-sa"

admin_principal_arns = [
  "arn:aws:iam::673664038538:role/aws-reserved/sso.amazonaws.com/eu-west-2/AWSReservedSSO_TeamCharlie-Engineer-Permission_cb7e2f938a268948"
]
