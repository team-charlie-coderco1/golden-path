Terraform bootstrap
===================

This directory manages the AWS resources required before the deployment
pipelines can run.

The Terraform state bucket and project budget must survive platform
teardown. Changes are applied by an engineer through AWS SSO following
independent review.

Resources
---------

| Resource | Purpose |
|---|---|
| S3 state bucket | Stores Terraform state for each infrastructure root |
| Bucket versioning | Allows previous state versions to be recovered |
| Server-side encryption | Encrypts state using AES256 |
| Public access block | Prevents public access to Terraform state |
| Bucket ownership controls | Disables ACLs through BucketOwnerEnforced |
| Bucket policy | Restricts access to authorised IAM roles |
| AWS Budget | Monitors monthly project spending |

The state bucket also has Terraform lifecycle protection through
`prevent_destroy`.

Files
-----

| File | Purpose |
|---|---|
| [main.tf](main.tf) | Provider, backend, state bucket and access policies |
| [budget.tf](budget.tf) | Project budget and email notifications |
| [terraform.tfvars.example](terraform.tfvars.example) | Example budget configuration |
| `.terraform.lock.hcl` | Provider dependency lock file |

Project budget
--------------

| Setting | Value |
|---|---|
| Budget name | `golden-path-project-budget` |
| Monthly budget | $200 USD |
| Actual spend alerts | 20%, 40%, 60%, 80% and 100% |
| Forecast alert | 100% of the monthly budget |
| Notification recipients | `budget_alert_emails` |

Configure the notification recipients in a local `terraform.tfvars` file.

```hcl
budget_alert_emails = ["you@example.com", "teammate@example.com"]
```

Keep real email addresses outside version control.

AWS billing information can be delayed. Budget notifications do not
automatically stop resources or prevent additional spending.

The monthly budget resets at the beginning of each calendar month.
Track total project spending separately if the simulation spans
multiple months.

Remote state
------------

The state bucket is `golden-path-state-673664038538` in `eu-west-2`.

Each Terraform root has a separate state key.

| State key | Purpose |
|---|---|
| `bootstrap/terraform.tfstate` | State bucket and budget |
| `oidc/terraform.tfstate` | GitHub authentication and IAM permissions |
| `persistent/terraform.tfstate` | Persistent Front Door infrastructure |
| `platform/terraform.tfstate` | Shared platform infrastructure |
| `services/` | Individual service infrastructure state files |

Terraform uses native S3 state locking through `use_lockfile = true`.
Lock files are stored alongside their corresponding state files.

The DynamoDB ledger managed by the
[persistent configuration](../persistent/main.tf) records service
onboarding progress and coordinates concurrent requests.

State access
------------

| Role | Responsibility |
|---|---|
| Team Charlie engineer SSO role | Administration of foundational infrastructure |
| `team-charlie-terraform-plan` | Read infrastructure state and manage permitted locks |
| `team-charlie-terraform-apply` | Update platform and service state |
| `team-charlie-terraform-destroy-plan` | Read platform state for destruction planning |
| `team-charlie-terraform-destroy` | Update platform state during approved destruction |

The bucket policy protects bootstrap and OIDC state from deployment
workflows.

The destroy roles are restricted to the platform state file and its
corresponding lock file.

The policy also prevents deletion of protected state files and their
previous versions. Lock files are handled separately so Terraform can
release them after an operation.

Making changes
--------------

Authenticate with AWS SSO and confirm the account before running Terraform.

```bash
export AWS_PROFILE=team-charlie
export AWS_REGION=eu-west-2

aws sso login --profile team-charlie

aws sts get-caller-identity
```

The expected account is `673664038538`.

From the repository root, enter the bootstrap directory.

```bash
cd terraform/bootstrap
```

For first-time local configuration, copy the example file and add the
approved email addresses.

```bash
cp -n terraform.tfvars.example terraform.tfvars
```

Initialise and validate the configuration.

```bash
terraform fmt -check

terraform init -reconfigure -lockfile=readonly

terraform validate
```

Generate a saved plan outside the repository.

```bash
umask 077

PLAN_DIR=$(mktemp -d)

terraform plan -out="$PLAN_DIR/bootstrap.tfplan"

terraform show -no-color "$PLAN_DIR/bootstrap.tfplan"

shasum -a 256 "$PLAN_DIR/bootstrap.tfplan"
```

Have another engineer review the proposed changes. Pay particular
attention to bucket policies, state access and resource deletion.

Confirm that the saved plan checksum matches the reviewed checksum
before applying.

```bash
terraform apply "$PLAN_DIR/bootstrap.tfplan"

terraform plan
```

The final plan should show no outstanding changes.

Operational rules
-----------------

- Never delete the state bucket or its previous versions during routine cleanup.
- Keep local variable files, saved plans and credentials outside Git.
- Commit the Terraform provider lock file.
- Use `terraform init -reconfigure` when reconnecting to the existing backend.
- Investigate unexpected resource creation or deletion before applying.
- Review bucket policy changes independently to avoid locking the team out.
- Keep resources with a separate lifecycle in their own Terraform roots.

The existing AWS account has already been bootstrapped. Do not repeat
the initial state migration during a normal deployment or rebuild.

Related documentation
---------------------

- [GitHub OIDC configuration](../oidc/README.md)
- [Platform infrastructure](../platform/README.md)
- [Deployment pipelines](../../docs/pipelines.md)
- [Teardown procedure](../../docs/teardown.md)
- [Cleanup verification](../../docs/verify-clean.md)
