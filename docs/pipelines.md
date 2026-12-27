# CI/CD pipelines

This page describes the GitHub Actions workflows used by the Golden Path platform, when they run, which permissions they require and how to investigate failures.

All workflows are stored in [`.github/workflows/`](../.github/workflows/).

AWS authentication uses GitHub OpenID Connect (OIDC) and short-lived credentials. The platform operates in `eu-west-2`.

## Workflow overview

| Workflow | Trigger | AWS role | GitHub environment |
|---|---|---|---|
| Terraform Validation | Standard pull requests into `develop` or `main`, reusable calls | `team-charlie-terraform-plan` | None |
| Dependabot Validation | Eligible GitHub Actions dependency updates into `develop` | None | None |
| Terraform Apply | Relevant changes pushed to `main`, reusable call | `team-charlie-terraform-apply` | None |
| Terraform Destroy | Manual dispatch from `main` | `team-charlie-terraform-destroy-plan` and `team-charlie-terraform-destroy` | `destroy-platform` for execution |
| Terraform Services | Service infrastructure changes | Terraform plan or apply role | None |
| Verify AWS OIDC Authentication | OIDC changes or manual dispatch | Terraform plan or apply role | None |
| Build and Push | Called by a service workflow | Service-specific ECR publishing role | `gitops-dev` for optional digest updates |
| Promote Image | Manual dispatch from `main` | None | None |
| Front Door | Manual dispatch from `main` | `team-charlie-front-door` | None |
| Front Door Issue | New service issue or manual dispatch | `team-charlie-front-door` | None |
| Test GitHub App | Manual dispatch from `main` | None | None |

## What happens when I merge to main?

The workflows that run depend on the files changed.

| Changes | Behaviour |
|---|---|
| `terraform/platform/**` | Terraform Apply runs against the platform |
| `terraform/modules/**` | Terraform Apply runs against the platform |
| `.github/workflows/terraform-apply.yml` | Terraform Apply runs against the platform |
| `.github/workflows/terraform-validation.yml` | Terraform Apply runs against the platform |
| `terraform/services/<service>/<environment>/**` | Terraform Services detects and applies the affected service configuration |
| `terraform/oidc/**` | OIDC authentication checks run |
| `.github/workflows/verify-oidc.yml` | OIDC authentication checks run |
| Documentation only | No automatic infrastructure deployment |

Multiple workflows can run when a merge contains changes across several paths.

Merging into `develop` does not automatically apply platform infrastructure.

Terraform Destroy, image promotion and GitHub App testing require manual invocation. Service image builds are triggered through the calling service repository.

## Terraform workflows

### 1. Terraform Validation

**File:** [terraform-validation.yml](../.github/workflows/terraform-validation.yml)

**When it runs:** Pull requests targeting `develop` or `main`, and authorised calls from other workflows.

**AWS role:** `team-charlie-terraform-plan`

**GitHub environment:** None

Standard pull requests validate Terraform configuration and generate a plan for review before infrastructure changes are applied. Dependabot pull requests follow the separate validation process documented below.

- Checks Terraform formatting and configuration validity.
- Validates the example service configuration during platform validation.
- Authenticates to AWS using OIDC.
- Generates and publishes a sanitised plan summary.
- Stores the encrypted Terraform plan for the apply workflow when targeting `main`.

**When it fails:** Check the first failed step for formatting errors, invalid configuration, missing variables, provider checksum mismatches or AWS authentication failures. Confirm the required secrets are available to the workflow. Correct the problem and push an updated commit for validation.

#### Dependabot validation

Dependabot checks for GitHub Actions version updates weekly using
[dependabot.yml](../.github/dependabot.yml).

Version update pull requests target `develop` and follow the standard
promotion process to `main`.

Eligible Dependabot pull requests use a separate validation job with
read-only repository permissions.

| Validation step | Dependabot PR | Standard PR |
|---|---|---|
| Terraform formatting | Yes | Yes |
| Terraform initialisation without backend | Yes | Yes |
| Terraform validation | Yes | Yes |
| Example service validation | Yes | Yes, during platform validation |
| Actionlint | Yes | No |
| AWS OIDC authentication | No | Yes |
| Remote Terraform backend access | No | Yes |
| Terraform plan | No | Yes |
| Publish plan summary | No | Yes |
| Encrypted plan artifact | No | When targeting `main` |

**Security controls**

- Identify Dependabot using the pull request author.
- Accept updates from the same repository targeting `develop`.
- Restrict eligible changes to YAML files under `.github/workflows/`.
- Grant read-only repository access.
- Exclude Dependabot from AWS authentication and Terraform planning.
- Keep Terraform secrets out of the dependency validation job.

**Review and promotion**

1. Review the dependency release notes and any breaking changes.
2. Verify that third-party actions remain pinned to full commit SHAs.
3. Confirm that Dependabot validation passes.
4. Review and merge the dependency update into `develop`.
5. Promote `develop` to `main` through the standard pull request process.
6. Review the Terraform plan and obtain the required approval before merging.

Dependabot security updates may target the default branch directly.
These updates must be reviewed promptly and routed through `develop`
before promotion to `main`.

**Required status check**

The `Terraform Validate and Plan` check evaluates the results of the
appropriate validation jobs.

- Dependabot pull requests require successful dependency validation,
  with Terraform planning and publication skipped.
- Standard pull requests require successful Terraform planning and
  plan publication, with dependency validation skipped.

Any unexpected combination of results fails the check. Repository
rulesets must require this check on both `develop` and `main` to
enforce it before merging.

**When it fails:** Check the target branch, changed file paths,
Terraform formatting, provider checksums and Actionlint output.
Investigate compatibility issues with the proposed action version.
Do not expose AWS credentials or Terraform secrets to resolve
dependency validation failures.

### 2. Terraform Apply

**File:** [terraform-apply.yml](../.github/workflows/terraform-apply.yml)

**When it runs:** Relevant changes pushed to `main` or an authorised reusable workflow call from a push to `main`.

**AWS role:** `team-charlie-terraform-apply`

**GitHub environment:** None

Applies the reviewed Terraform plan associated with the merged pull request.

- Identifies the corresponding pull request and validation run.
- Downloads and decrypts the approved plan artifact.
- Verifies the commit, Terraform version, working directory and plan checksum.
- Initialises Terraform and applies the saved plan.
- Removes temporary plan files.

Platform deployments use `terraform/platform`. Service deployments use the working directory supplied by Terraform Services.

**When it fails:** Check that the corresponding validation run succeeded and its plan artifact is available. Investigate stale plans, checksum mismatches, state locks and missing IAM permissions. If the plan is stale, generate and review a replacement through the normal pipeline.

### 3. Terraform Destroy

**File:** [terraform-destroy.yml](../.github/workflows/terraform-destroy.yml)

**When it runs:** Manually from `main`, selecting `platform` and entering `DESTROY` as confirmation.

**AWS roles:**

- `team-charlie-terraform-destroy-plan` generates the destruction plan.
- `team-charlie-terraform-destroy` executes the approved destruction plan.

**GitHub environment:** `destroy-platform` for execution

Destroys temporary platform infrastructure through a controlled approval process.

- Generates and validates a destruction plan.
- Checks that proposed deletions are within the authorised resource scope.
- Encrypts and stores the destruction plan.
- Requires independent environment approval before execution.
- Applies the saved destruction plan.
- Checks Terraform state and remaining tagged AWS resources.

Follow the [teardown runbook](teardown.md) before starting the workflow.

**When it fails:** Check the approval status, Terraform state lock, IAM permissions and remaining AWS dependencies. Kubernetes-managed load balancers, security groups and network interfaces can prevent VPC deletion. Follow the teardown runbook and [cleanup verification guide](verify-clean.md) before retrying.

### 4. Terraform Services

**File:** [terraform-services.yml](../.github/workflows/terraform-services.yml)

**When it runs:** Pull requests targeting `develop` or `main`, and pushes to `main` that change service infrastructure. The `_example` directory is excluded from deployment triggers.

**AWS roles:**

- `team-charlie-terraform-plan` for pull requests.
- `team-charlie-terraform-apply` for deployments.

**GitHub environment:** None

Manages infrastructure for individual services using the reusable Terraform validation and apply workflows. Dependabot pull requests are excluded from service planning.

Service configurations follow this structure:

```text
terraform/services/<service>/<environment>/main.tf
```

The detection step identifies the affected service and environment. Each service environment uses a separate Terraform state key.

**When it fails:** Check that the changed files belong to exactly one service and environment, that the directory contains `main.tf` and that the environment is `dev` or `prod`. For subsequent failures, inspect the called validation or apply workflow.

### 5. Verify AWS OIDC Authentication

**File:** [verify-oidc.yml](../.github/workflows/verify-oidc.yml)

**When it runs:** Non-Dependabot pull requests affecting OIDC configuration or this workflow, relevant pushes to `main`, and manual dispatch.

**AWS roles:**

- `team-charlie-terraform-plan`
- `team-charlie-terraform-apply`

**GitHub environment:** None

Verifies that GitHub Actions can authenticate to AWS using the intended roles.

- Pull requests verify access to the plan role.
- Runs on `main` outside pull requests verify access to the apply role.
- Pull requests and runs outside `main` verify that unauthorised apply role assumption is denied.

An expected access denial during the negative test is a successful result.

**When it fails:** Check the AWS account ID, OIDC provider, role trust policies, workflow permissions and GitHub subject claim. If an unauthorised role assumption succeeds, investigate the trust policy before proceeding with deployments.

## Container image workflows

### 6. Build and Push

**File:** [build-and-push.yml](../.github/workflows/build-and-push.yml)

**When it runs:** Called by a service repository through `workflow_call`. Supported events are pull requests and pushes to `main`.

**AWS role:** Service-specific ECR publishing role supplied through `aws-role-arn`.

**GitHub environment:** `gitops-dev` for optional development digest updates.

Builds the service container image and publishes it to Amazon ECR for eligible pushes to `main`.

- Pull requests build the image without publishing it.
- Eligible main branch builds publish the existing build artifact to ECR.
- Template repositories are excluded from image publication.
- The workflow returns the published image digest and immutable image reference.
- When `dev-service` is configured, the workflow can update the development GitOps image digest.

**When it fails:** Check the Dockerfile, build logs, ECR repository, AWS account ID and publishing role. For GitOps update failures, verify the service name, image repository, GitHub App credentials and `gitops-dev` environment configuration.

See the [build and push guide](build-and-push.md) and [shared workflow usage guide](shared-workflows.md).

### 7. Promote Image

**File:** [promote-image.yml](../.github/workflows/promote-image.yml)

**When it runs:** Manually from `main` with a service name and expected image digest.

**AWS role:** None

**GitHub environment:** None

Promotes an existing development image digest to production without rebuilding or republishing the image.

- Authenticates to the GitOps repository using a GitHub App.
- Validates the service configuration and expected digest.
- Confirms the development and production image repositories match.
- Updates only the production digest.
- Opens a GitOps pull request for independent review.

If production already uses the requested digest, no new pull request is required.

**When it fails:** Confirm the service exists in both environments, the expected digest matches the tested development image and the GitHub App can create branches and pull requests. If development has changed since testing, retest before promoting.

See the [image promotion guide](image-promotion.md).

## Service onboarding workflows

### 8. Front Door

**File:** `front-door.yml`

**When it runs:** Manually from `main` with the service name, team and owner.

**AWS role:** `team-charlie-front-door`

**GitHub environment:** None

Processes a service request and creates a pull request in the GitOps repository.

- Validates service ownership and naming requirements.
- Acquires a lease in the DynamoDB request ledger.
- Creates or reuses the service branch.
- Creates development and production service configurations.
- Opens or reuses the GitOps pull request.
- Records completed steps in the ledger.

Repeated requests reuse completed work. An interrupted request can resume from the missing step.

**When it fails:** Check the service name, reserved names, DynamoDB ledger access and GitHub App permissions. Resolve the underlying issue and rerun the request using the same service details. Leave the failure simulation input set to `none` during normal use.

### 9. Front Door Issue

**File:** `front-door-issue.yml`

**When it runs:** When a new issue carrying the `new-service` label is opened, or manually from `main` using an existing issue number.

**AWS role:** `team-charlie-front-door`

**GitHub environment:** None

Processes requests submitted through the New service issue form.

- Checks the requester's author association and issue eligibility.
- Reads the service name, squad, language, workload type and AWS requirements.
- Accepts supported web service requests.
- Invokes the Front Door runner.
- Posts progress and the resulting GitOps pull request link on the issue.

The AWS role is used for the request ledger. GitHub App authentication provides access to the GitOps repository.

**When it fails:** Check the issue comments, `new-service` label, issue status, requester eligibility and submitted values. After correcting the problem, manually rerun the workflow with the original issue number.

### 10. Test GitHub App

**File:** [test-github-app.yml](../.github/workflows/test-github-app.yml)

**When it runs:** Manually from `main`.

**AWS role:** None

**GitHub environment:** None

Tests GitHub App authentication and repository creation using the Go service template.

The workflow creates or retrieves the private `live-11-app-test` repository, verifies its repository ID and visibility, and checks that expected template files exist.

**When it fails:** Check the GitHub App installation, application ID, private key, repository administration permissions and access to the Go template. Confirm the test repository is accessible to the installation.

## Investigating a failed run

1. Open the repository's **Actions** tab.
2. Select the failed workflow run.
3. Open the first failed job and expand the failed step.
4. Check the triggering event, branch, commit and workflow inputs.
5. Use the relevant troubleshooting guidance above.
6. Correct the underlying issue before retrying.

A skipped job can be expected when its event, branch or input conditions are not satisfied.

Use the GitHub CLI to inspect recent runs and failed logs:

```bash
gh run list --limit 10

gh run view <run-id>

gh run view <run-id> --log-failed
```

Run these commands from the repository in which the workflow was triggered.

Never expose private keys, decrypted Terraform plans, authentication tokens or other credentials when sharing failure logs.
