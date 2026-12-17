# AWS Resource Tagging

## Required Tags

All taggable AWS resources managed by the platform Terraform configurations must have the following tags:

| Tag | Shared platform value |
|---|---|
| `Team` | `platform` |
| `Service` | `platform` |
| `Environment` | `shared` |
| `CostCentre` | `engineering` |

These values identify resource ownership, purpose, environment and cost allocation.

## Implementation

The AWS provider uses `default_tags` to apply the required tags automatically to supported resources.

```hcl
provider "aws" {
  region              = var.aws_region

  default_tags {
    tags = var.default_tags
  }
}
```

The `default_tags` variable defines the shared values and validates that all four required tags are present and non-empty.

Resources can also have additional resource-specific tags, such as `Name`. These are combined with the provider defaults.

## Verification

Run `terraform plan` and check that supported resources include the required tags in their `tags` or `tags_all` attributes.

After applying, verify deployed resources using the AWS Resource Groups Tagging API or the AWS Console.

## Limitations

Not all AWS resources support tagging. Resources that do not support tags cannot inherit provider defaults. For example, IAM role policy attachments are associations and are not independently taggable.

Where a resource shows tags as `known after apply`, verify the actual tags after deployment.
