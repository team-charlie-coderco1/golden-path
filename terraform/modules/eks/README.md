EKS Module
==========

Overview
--------

Provisions an AWS EKS cluster and managed node group for running containerised workloads.

Resources
---------

- EKS cluster
- Managed node group
- VPC CNI, CoreDNS and kube-proxy add-ons
- EKS Pod Identity Agent
- EKS access entries and cluster administrator policy associations

Requirements
------------

- Terraform >= 1.15.0
- AWS provider `~> 6.75.0`

Inputs
------

- `cluster_name` – EKS cluster name.
- `cluster_role_arn` – Cluster IAM role ARN.
- `cluster_version` – Kubernetes version.
- `private_subnet_ids` – Private subnet IDs.
- `public_access_cidrs` – Allowed API endpoint CIDRs.
- `node_role_arn` – Node group IAM role ARN.
- `instance_types` – Worker node instance types.
- `capacity_type` – Node capacity type.
- `desired_size`, `min_size`, `max_size` – Node group scaling settings.
- `max_unavailable` – Maximum unavailable nodes during updates.
- `default_tags` – Standard resource tags.
- `admin_principal_arns` – IAM principals granted cluster administrator access.

Outputs
-------

- `eks_cluster_name`
- `eks_cluster_endpoint`
- `eks_cluster_arn`
- `cluster_security_group_id`
- `eks_node_group_name`
- `eks_node_group_arn`

Cluster access
--------------

The cluster has both private and public API endpoints enabled.
Public access is restricted to the CIDRs supplied by the platform root.

CodeBuild uses the private endpoint for Kubernetes bootstrap and teardown.

The EBS CSI driver is managed separately in
[ebs-csi.tf](../../platform/ebs-csi.tf).
