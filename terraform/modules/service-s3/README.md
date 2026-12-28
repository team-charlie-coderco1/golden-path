modules/service-s3
==================

Creates a secure S3 bucket and a scoped IAM policy for an individual service.

The module has no state or provider configuration of its own. It is called from a service root under terraform/services/.

What it creates
---------------

| Resource | Configuration |
|---|---|
| S3 bucket | Name starts with linkly-svc- |
| Public access block | All four public access restrictions enabled |
| Encryption | AES256 encryption at rest |
| IAM policy | Access restricted to the service's own bucket |

Usage
-----

```hcl
module "service_s3" {
  source      = "../../modules/service-s3"
  bucket_name = "linkly-svc-example-unique-suffix"
}
```

Inputs
------

| Name | Type | Description |
|---|---|---|
| bucket_name | string | Globally unique bucket name starting with linkly-svc- |

Outputs
-------

| Name | Description |
|---|---|
| bucket_name | Name of the S3 bucket |
| bucket_arn | ARN of the S3 bucket |
| policy_arn | ARN of the scoped IAM policy |

Security
--------

- All public access is blocked.
- Objects are encrypted at rest using AES256.
- Non-empty buckets cannot be forcibly destroyed.
- IAM permissions are restricted to the service's own bucket.
- Object deletion permissions are not granted.
- The policy contains no unrestricted actions or resources.

Tags
----

The four mandatory tags are inherited from the caller's AWS provider default_tags:

- Team
- Service
- Environment
- CostCentre

No AWS provider block should be added to this module.

Versions
--------

- Terraform >= 1.15.0
- AWS provider ~> 6.75.0

Pod Identity integration
------------------------

Pass the scoped policy ARN to the Pod Identity module:

```hcl
named_policy_arns = {
  s3 = module.service_s3.policy_arn
}
```

Validation
----------

The example service configuration combines the S3 and Pod Identity
modules, including the service permissions boundary.

Run the following commands from the repository root.

```bash
terraform fmt -check -recursive terraform/modules/service-s3

terraform -chdir=terraform/services/_example init -backend=false

terraform -chdir=terraform/services/_example validate
```

These checks validate the Terraform configuration without provisioning
AWS resources.

Review the generated Terraform plan before deploying a service.
Confirm that the IAM policy is scoped to the intended service and
the workload role has the required permissions boundary.
