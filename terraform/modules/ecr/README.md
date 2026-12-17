# modules/ecr

Creates one ECR repository for one service. Tags can't be overwritten, every push is scanned, images are encrypted, and old images are removed automatically.

This is a **module**. It has no state of its own. A service root (`terraform/services/<name>/`) calls it, so each service gets its own repository and its own state.

## What it creates

| Resource | Setting | Why |
|---|---|---|
| `aws_ecr_repository` | Immutable tags | A tag can never point to a different image, so what we scanned is what we deploy |
| | Scan on push | Every image is checked for known vulnerabilities when it is pushed |
| | AES256 encryption | Images are encrypted at rest, with no extra cost |
| `aws_ecr_lifecycle_policy` | Keep the last N images | Old images are deleted, so storage doesn't grow without limit |

## Usage

```hcl
module "ecr" {
  source          = "../../modules/ecr"
  repository_name = "orders"
  # max_image_count = 10   # optional
}
```

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| `repository_name` | `string` | none (required) | Repository name, normally the service name |
| `max_image_count` | `number` | `10` | How many images to keep. Older ones are deleted |

## Outputs

| Name | Description |
|---|---|
| `repository_url` | Where to push and pull images |
| `repository_arn` | The repository ARN, for IAM policies |
| `repository_name` | The repository name |

## Tags

The module sets **no tags itself**. The four standard tags (`Team`, `Service`, `Environment`, `CostCentre`) come from the caller's provider `default_tags`.

For that reason, **never add a `provider "aws"` block to this module.** A module with its own provider block ignores the caller's provider, and the repository ends up with no tags. This happened while building the module and was fixed by removing the block. `versions.tf` only declares which provider and version the module needs.

## Versions

- Terraform `>= 1.15.0`
- AWS provider `~> 6.75.0`

These match the roots and the other modules. Change them together.

## Testing it

`examples/basic` is a small caller you can plan, and apply once if you need to check the tags. It is not used by any real root.

```bash
cd terraform/modules/ecr/examples/basic
terraform init
terraform plan
```

The plan should show `IMMUTABLE`, `scan_on_push = true`, `AES256` and the lifecycle policy.

To check the tags on a real repository:

```bash
ARN=$(aws ecr describe-repositories --repository-names <name> \
  --region eu-west-2 --query 'repositories[0].repositoryArn' --output text)
aws ecr list-tags-for-resource --resource-arn "$ARN" --region eu-west-2
```

If you apply the example, destroy it straight away and confirm that nothing is left. Don't commit its `.terraform` folder, lock file or state.

## Rules

1. Don't put the repository in `terraform/platform`. Teardown would delete it or fail, because a repository with images can't be removed without `force_delete`.
2. `force_delete` is left off on purpose, so a repository with images is not removed by accident.
3. No provider block in this module (see Tags).
4. Don't weaken the settings above (mutable tags, scan off) without an ADR.