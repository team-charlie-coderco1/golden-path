# EKS Module

## Overview

Provisions an AWS EKS cluster and managed node group for running containerised workloads.

## Resources

- EKS cluster
- Managed node group
- VPC CNI, CoreDNS and kube-proxy add-ons

## Requirements

- Terraform >= 1.14.5
- AWS provider

## Inputs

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
- `tags` – Resource tags.

## Outputs

- `eks_cluster_name`
- `eks_cluster_endpoint`
- `eks_cluster_arn`
- `cluster_security_group_id`
- `eks_node_group_name`
- `eks_node_group_arn`