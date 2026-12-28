GitHub Actions and AWS authentication
======================================

This directory manages the IAM roles and permissions that allow GitHub Actions to access AWS using OpenID Connect (OIDC).

GitHub Actions obtains short-lived AWS credentials for each authorised workflow. No long-lived AWS access keys are stored in GitHub.

The OIDC configuration is managed separately from the platform. An engineer applies reviewed changes through AWS SSO so that the deployment pipeline cannot grant itself additional permissions through its normal Terraform apply process.

IAM roles
---------

| Role | Purpose |
|---|---|
| `team-charlie-terraform-plan` | Reads infrastructure and generates Terraform plans for pull requests |
| `team-charlie-terraform-apply` | Applies reviewed infrastructure changes from main |
| `team-charlie-terraform-destroy-plan` | Reads infrastructure and generates destruction plans |
| `team-charlie-terraform-destroy` | Executes approved destruction plans |
| `team-charlie-front-door` | Updates the Front Door onboarding ledger in DynamoDB |

The CodeBuild bootstrap and teardown execution roles are managed in [codebuild.tf](../platform/codebuild.tf). These roles are assumed by AWS CodeBuild.

Trust policies
--------------

The GitHub OIDC provider uses the audience `sts.amazonaws.com`.

The trust policies use the following repository identity.

```text
repo:team-charlie-coderco1@368237600/golden-path@1478510907
```

The organisation and repository IDs form part of the subject GitHub supplies to AWS.

Each role restricts which GitHub context can assume it.

| Role | Required subject suffix |
|---|---|
| Terraform plan | `:pull_request` |
| Terraform apply | `:ref:refs/heads/main` |
| Terraform destroy plan | `:ref:refs/heads/main` |
| Terraform destroy | `:environment:destroy-platform` |
| Front Door | `:ref:refs/heads/main` |

A merge into `develop` does not authorise a platform apply.

The destroy execution role trusts the protected GitHub environment. The workflow also checks the branch and requires confirmation before destruction.

Keep the repository identity and subject conditions exact. Changes to the organisation, repository or GitHub environment must be checked against the trust policies.

Permissions
-----------

**Terraform plan**

The plan role uses AWS ReadOnlyAccess alongside permissions for Terraform state and lock files.

ReadOnlyAccess is broad and should be reviewed when narrowing the permissions required for planning.

**Terraform apply**

The apply role provisions platform infrastructure, manages approved IAM roles and policies, and starts the CodeBuild bootstrap project.

The permissions required for CodeBuild are defined separately so they can be reviewed alongside changes to the bootstrap and teardown projects.

**Terraform destroy**

Planning and execution use separate roles. The planning role discovers resources while the execution role has the permissions needed to remove approved platform resources.

The destruction workflow uses CodeBuild to clean up Kubernetes resources before removing the cluster.

**Front Door**

The Front Door role has permission to update the onboarding ledger in DynamoDB. The ledger records progress and allows interrupted onboarding requests to resume.

Service permissions boundary
----------------------------

Service workload roles must use the `linkly-service-permissions-boundary` managed policy.

The boundary limits the maximum permissions available to service roles to the approved S3 and SQS operations and resource patterns.

Each service still needs its own IAM policy granting access to the resources it uses.

The apply role also has guardrails to prevent service roles from being created without the required boundary or having the boundary removed or replaced without authorisation.

Platform components such as the EBS CSI controller have dedicated permissions for their own responsibilities.

Files
-----

| File | Purpose |
|---|---|
| [main.tf](main.tf) | OIDC provider, repository identity, plan and apply roles, state access |
| [apply-permissions.tf](apply-permissions.tf) | Infrastructure provisioning permissions |
| [destroy-permissions.tf](destroy-permissions.tf) | Destruction roles, discovery and execution permissions |
| [codebuild-permissions.tf](codebuild-permissions.tf) | Permissions for managing and running CodeBuild projects |
| [service-permissions-boundary.tf](service-permissions-boundary.tf) | Service workload boundary and apply role guardrails |
| [front-door.tf](front-door.tf) | Front Door authentication and ledger access |

Terraform state
---------------

| Setting | Value |
|---|---|
| Bucket | `golden-path-state-673664038538` |
| Key | `oidc/terraform.tfstate` |
| Region | `eu-west-2` |
| Encryption | Enabled |
| S3 state locking | Enabled |

The OIDC state is independent of the platform state and survives platform destruction.

The deployment roles use state and lock file patterns for platform and service infrastructure. Adding a service does not require a separate state key entry in the OIDC configuration.

Making changes
--------------

Changes to this directory require independent review before they are applied.

Authenticate with AWS SSO and confirm that you are using the Team Charlie account.

```bash
export AWS_PROFILE=team-charlie
export AWS_REGION=eu-west-2

aws sso login --profile team-charlie

aws sts get-caller-identity
```

The expected AWS account is `673664038538`.

From the repository root, initialise and validate the configuration.

```bash
cd terraform/oidc

terraform fmt -check

terraform init \
  -reconfigure \
  -input=false \
  -lockfile=readonly

terraform validate
```

Generate a saved plan outside the repository.

```bash
umask 077

PLAN_DIR=$(mktemp -d)

terraform plan \
  -out="$PLAN_DIR/oidc.tfplan"

terraform show -no-color "$PLAN_DIR/oidc.tfplan"

shasum -a 256 "$PLAN_DIR/oidc.tfplan"
```

Review the proposed changes with another engineer. Include the relevant plan changes and SHA256 checksum in the pull request, taking care to remove any sensitive information.

Before applying, confirm the AWS account and compare the saved plan checksum with the reviewed checksum.

Only apply the exact plan that was approved.

```bash
terraform apply "$PLAN_DIR/oidc.tfplan"
```

Run a further plan to confirm there are no outstanding changes.

```bash
terraform plan
```

If Terraform reports that the saved plan is stale, generate a new plan and have it reviewed again.

Apply any required OIDC changes before deploying platform changes that depend on the new permissions.

Checking the trust policies
---------------------------

The [Verify AWS OIDC workflow](../../.github/workflows/verify-oidc.yml) checks GitHub authentication against the configured AWS roles.

To inspect a live trust policy:

```bash
aws iam get-role \
  --role-name team-charlie-terraform-plan \
  --query 'Role.AssumeRolePolicyDocument'
```

To inspect the policies attached to the apply role:

```bash
aws iam list-attached-role-policies \
  --role-name team-charlie-terraform-apply

aws iam list-role-policies \
  --role-name team-charlie-terraform-apply
```

When investigating a permission failure, identify the role that made the request and the AWS action that was denied. Check CloudTrail and the relevant policy before changing permissions.

Outputs
-------

| Output | Description |
|---|---|
| `oidc_provider_arn` | GitHub OIDC provider ARN |
| `plan_role_arn` | Terraform plan role ARN |
| `apply_role_arn` | Terraform apply role ARN |
| `destroy_plan_role_arn` | Terraform destroy planning role ARN |
| `destroy_role_arn` | Terraform destroy execution role ARN |
| `service_permissions_boundary_arn` | Service workload permissions boundary ARN |

Security requirements
---------------------

- Use AWS SSO for manual administration.
- Keep long-lived AWS credentials out of GitHub and the repository.
- Require independent review of IAM and trust policy changes.
- Keep Terraform planning, deployment and destruction permissions separate.
- Never grant AdministratorAccess to the deployment roles.
- Keep saved Terraform plans and local state files out of Git.
- Keep the provider lock file under version control.

Related documentation
---------------------

- [Platform infrastructure](../platform/README.md)
- [Deployment pipelines](../../docs/pipelines.md)
- [Teardown procedure](../../docs/teardown.md)
- [Infrastructure decisions](../../docs/decisions.md)
