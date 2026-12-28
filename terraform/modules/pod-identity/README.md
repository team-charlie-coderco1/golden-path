EKS Pod Identity
================

This module creates a dedicated IAM role and associates it with a
Kubernetes service account.

Workloads receive temporary AWS credentials through the EKS Pod Identity
Agent without storing long-lived AWS credentials in the application.

How it works
------------

1. Terraform creates an IAM role for the workload.
2. The trust policy restricts access to the specified cluster, namespace
   and service account.
3. Terraform attaches the required IAM policies.
4. Terraform creates the EKS Pod Identity association.
5. The workload receives temporary credentials through the Pod Identity Agent.

Requirements
------------

- Terraform 1.15.0 or later.
- AWS provider compatible with `~> 6.75.0`.
- An EKS cluster with the Pod Identity Agent installed.
- A Kubernetes namespace and service account matching the association.
- IAM permissions appropriate for the workload.

Inputs
------

| Input | Description |
|---|---|
| `cluster_name` | EKS cluster name |
| `eks_cluster_arn` | Full EKS cluster ARN |
| `namespace` | Kubernetes namespace |
| `service_account` | Kubernetes service account |
| `role_name` | IAM role name |
| `permissions_boundary_arn` | Permissions boundary ARN or null for approved platform roles |
| `policy_arns` | List of managed policy ARNs |
| `named_policy_arns` | Managed policy ARNs indexed by stable names |
| `inline_policy_json` | Optional inline IAM policy |
| `default_tags` | Resource tags applied to the IAM role |

Permissions boundaries
----------------------

Service IAM roles must start with `linkly-svc-` and use the
`linkly-service-permissions-boundary` managed policy.

The boundary limits the maximum permissions available to a service.
The attached IAM policies determine which permissions the service receives
within that boundary.

Terraform rejects service roles that do not meet these requirements.

The following platform roles are exempt from the service boundary.

- `linkly-platform-role`
- `linkly-platform-cert-manager-role`
- `linkly-platform-external-dns-role`
- `linkly-platform-ebs-csi-role`

These roles have separate permissions for their platform responsibilities.

The boundary and associated deployment guardrails are defined in
[service-permissions-boundary.tf](../../oidc/service-permissions-boundary.tf).

Service example
---------------

The following configuration comes from the
[example service](../../services/_example/main.tf).

```hcl
module "service_s3" {
  source      = "../../modules/service-s3"
  bucket_name = var.bucket_name
}

data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

module "pod_identity" {
  source = "../../modules/pod-identity"

  cluster_name    = "linkly-platform"
  eks_cluster_arn = "arn:${data.aws_partition.current.partition}:eks:${var.aws_region}:${data.aws_caller_identity.current.account_id}:cluster/linkly-platform"
  namespace       = "example"
  service_account = "example"
  role_name       = "linkly-svc-example-role"

  permissions_boundary_arn = "arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:policy/linkly-service-permissions-boundary"

  named_policy_arns = {
    s3 = module.service_s3.policy_arn
  }

  default_tags = var.default_tags
}
```

Attaching policies
------------------

Use `policy_arns` when the policy ARNs are already known during planning.

Use `named_policy_arns` when another resource creates the policy in
the same Terraform plan.

```hcl
named_policy_arns = {
  s3 = module.service_s3.policy_arn
}
```

The map keys must be known during planning. Terraform can resolve the
policy ARN during apply.

Do not attach the same policy through both inputs.

Use `inline_policy_json` when the workload requires a dedicated inline
policy.

Outputs
-------

| Output | Description |
|---|---|
| `role_arn` | ARN of the workload IAM role |
| `association_id` | EKS Pod Identity association ID |

Verification
------------

Check the Pod Identity Agent and workload associations after deployment.

```bash
aws eks describe-addon \
  --cluster-name linkly-platform \
  --addon-name eks-pod-identity-agent \
  --region eu-west-2 \
  --query 'addon.status'

aws eks list-pod-identity-associations \
  --cluster-name linkly-platform \
  --region eu-west-2
```

Confirm that the workload uses the intended Kubernetes service account,
has access to its own AWS resources and cannot access resources outside
its permissions.

Related documentation
---------------------

- [Platform infrastructure](../../platform/README.md)
- [Service S3 module](../service-s3/README.md)
- [IAM and OIDC configuration](../../oidc/README.md)
