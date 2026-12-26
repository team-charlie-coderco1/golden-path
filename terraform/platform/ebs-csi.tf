module "pod_identity_ebs_csi" {
  source          = "../modules/pod-identity"
  cluster_name    = var.cluster_name
  role_name       = "linkly-platform-ebs-csi-role"
  namespace       = "kube-system"
  service_account = "ebs-csi-controller-sa"
  eks_cluster_arn = module.eks.eks_cluster_arn
  default_tags    = var.default_tags

  policy_arns = [
    "arn:aws:iam::aws:policy/AmazonEBSCSIDriverPolicyV2"
  ]

  permissions_boundary_arn = null
}

resource "aws_eks_addon" "ebs_csi_driver" {
  cluster_name  = var.cluster_name
  addon_name    = "aws-ebs-csi-driver"
  addon_version = "v1.70.0-eksbuild.1"

  tags = var.default_tags

  depends_on = [
    module.eks,
    module.pod_identity_ebs_csi
  ]
}
