# EKS Pod Identity Module

## Overview

This Terraform module creates an IAM role and an EKS Pod Identity association for a Kubernetes workload.

It allows workloads to access AWS services using temporary credentials without storing long-lived AWS access keys or sharing unnecessary permissions through the worker node IAM role.

## How it works

1. Terraform creates a dedicated IAM role for the workload.
2. The role trust policy allows the EKS Pod Identity service to assume the role.
3. The trust policy restricts access to the specified EKS cluster, namespace and service account.
4. Terraform attaches the IAM policies provided to the role.
5. Terraform creates an EKS Pod Identity association between the IAM role and Kubernetes service account.
6. The workload receives temporary AWS credentials through the EKS Pod Identity Agent.

## Requirements

- An existing EKS cluster.
- The Amazon EKS Pod Identity Agent add-on installed.
- A Kubernetes namespace and service account for the workload.
- An IAM policy granting only the AWS permissions required by the workload.
- The Terraform AWS provider.

The worker node IAM role must include the permissions required by the Pod Identity Agent. The `AmazonEKSWorkerNodePolicy` managed policy provides the required `eks-auth:AssumeRoleForPodIdentity` permission.

## Module inputs

| Input | Description |
|---|---|
| `cluster_name` | Name of the EKS cluster |
| `cluster_arn` | ARN of the EKS cluster |
| `namespace` | Kubernetes namespace |
| `service_account` | Kubernetes service account |
| `role_name` | Name of the workload IAM role |
| `policy_arns` | IAM policy ARNs to attach to the role |
| `tags` | Resource tags |

## Example usage

The following example associates an IAM role with the `aws-node` service account used by the VPC CNI.

```hcl
module "vpc_cni_pod_identity" {
  source = "../../modules/pod-identity"

  cluster_name    = module.eks.cluster_name
  cluster_arn     = module.eks.cluster_arn
  namespace       = "kube-system"
  service_account = "aws-node"
  role_name       = "${module.eks.cluster_name}-vpc-cni-role"

  policy_arns = [
    "arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy"
  ]

  tags = var.tags
}
```

This is an illustrative example. The EKS module must expose the cluster name and ARN, and the VPC CNI association must be integrated into the root Terraform configuration.

## Security considerations

- Use a dedicated IAM role for each workload that requires AWS access.
- Attach only the permissions required by that workload.
- Restrict role trust policies to the intended cluster, namespace and service account.
- Avoid storing long-lived AWS credentials in Kubernetes Secrets.
- Do not attach workload-specific permissions unnecessarily to the worker node IAM role.

## Verification

After deployment:

1. Confirm the Pod Identity Agent add-on is active.
2. Confirm the Pod Identity association exists.
3. Confirm the workload uses the associated Kubernetes service account.
4. Verify the workload can access the AWS services permitted by its IAM role.
5. Confirm access to unauthorised AWS resources is denied.

## Policies created in the same Terraform plan

Use named_policy_arns when attaching policies whose ARNs are not
known until apply.

```hcl
named_policy_arns = {
  s3 = module.service_s3.policy_arn
}
```

The map keys must be known during planning. The policy ARN values
can be resolved during apply.

The existing policy_arns input remains supported for backwards
compatibility. Do not attach the same policy through both inputs.
