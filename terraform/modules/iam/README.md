IAM Module
==========

Purpose
-------

Creates the IAM roles required by Amazon EKS and its managed node groups.

Resources
---------

| Resource | Purpose |
|---|---|
| EKS cluster IAM role | Allows the EKS control plane to perform required AWS operations. |
| Node group IAM role | Allows EC2 worker nodes to interact with EKS and retrieve container images. |

Trust Relationships
-------------------

- Cluster role trusts `eks.amazonaws.com`.
- Node group role trusts `ec2.amazonaws.com`.
- Both roles allow `sts:AssumeRole`.

Attached Policies
-----------------

| Role | AWS Managed Policy |
|---|---|
| EKS cluster | `AmazonEKSClusterPolicy` |
| Node group | `AmazonEKSWorkerNodePolicy` |
| Node group | `AmazonEC2ContainerRegistryPullOnly` |
| Node group | `AmazonEKS_CNI_Policy` |

Inputs
------

| Variable | Description |
|---|---|
| `cluster_name` | Name of the EKS cluster. |
| `tags` | Map of standard resource tags. |

Outputs
-------

| Output | Description |
|---|---|
| `eks_cluster_role_arn` | ARN of the EKS cluster IAM role. |
| `eks_node_group_role_arn` | ARN of the managed node group IAM role. |

Workload permissions
--------------------

The node role provides the permissions required by the worker nodes
and VPC CNI.

Applications requiring AWS access receive dedicated IAM roles through
the [Pod Identity module](../pod-identity/README.md).

GitHub Actions roles are managed separately in the
[OIDC configuration](../../oidc/README.md).
