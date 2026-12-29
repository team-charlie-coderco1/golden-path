# Shared GitHub Actions workflows

Golden Path provides versioned GitHub Actions workflows for building,
publishing and promoting container images and managing Terraform
infrastructure.

Service repositories consume the shared build workflow using `@v1`.
Changes merged into the platform's main branch do not automatically
change the workflow version used by existing services.

## Available workflows

| Workflow | Purpose | Invocation |
|---|---|---|
| `build-and-push.yml` | Build and publish container images | Reusable workflow |
| `promote-image.yml` | Promote a tested image digest from dev to prod | Manual dispatch |
| `terraform-validation.yml` | Validate Terraform and generate plans | Reusable workflow or pull request |
| `terraform-apply.yml` | Apply approved Terraform plans | Reusable workflow or qualifying push to main |
| `terraform-destroy.yml` | Controlled infrastructure teardown | Reusable workflow or manual dispatch |
| `terraform-services.yml` | Manage service infrastructure | Qualifying pull request or push |

All six workflows are included in the
[v1.0.0 release](https://github.com/team-charlie-coderco1/golden-path/releases/tag/v1.0.0).

Only workflows declaring `workflow_call` can be referenced directly
using a job-level `uses` statement.

## 1. Add the build workflow to a service

### Prerequisites

- A service repository with GitHub Actions enabled.
- A working Dockerfile at the repository root.
- An Amazon ECR repository and authorised AWS publishing role for
  image publication.
- The repository variables listed below.

### Repository variables

Configure these under **Settings > Secrets and variables > Actions >
Variables** in the service repository.

| Variable | Required for | Description |
|---|---|---|
| `ECR_REPOSITORY` | Publishing | Provisioned ECR repository name |
| `ECR_PUBLISH_ROLE_ARN` | Publishing | AWS IAM role authorised to publish images |
| `AWS_ACCOUNT_ID` | Publishing | Target AWS account ID |
| `GITOPS_SERVICE` | Optional dev updates | Service directory name in the GitOps repository |

AWS authentication uses GitHub OIDC. Long-lived AWS access keys are
not required.

### Copy-paste example

Create `.github/workflows/build.yml` in the service repository.

```yaml
name: Build and Push

on:
  pull_request:
  push:
    branches:
      - main

permissions: {}

jobs:
  build-and-push:
    permissions:
      contents: read
      id-token: write

    uses: team-charlie-coderco1/golden-path/.github/workflows/build-and-push.yml@v1

    with:
      ecr-repository: ${{ vars.ECR_REPOSITORY }}
      aws-role-arn: ${{ vars.ECR_PUBLISH_ROLE_ARN }}
      aws-account-id: ${{ vars.AWS_ACCOUNT_ID }}
```

Commit the workflow to a feature branch and open a pull request.

Open the **Actions** tab in the service repository and confirm that
the Build and Push workflow completes successfully.

### Expected behaviour

| Event | Build | Publish to ECR |
|---|---|---|
| Service pull request | Yes | No |
| Authorised service push to main | Yes | Yes |
| Go template pull request | Yes | No |
| Go template push to main | Yes | No |

Publishing requires the appropriate AWS OIDC trust relationship and
service-specific IAM permissions.

### Image signing

The reusable build and push workflow handles image signing.

Service repositories grant the calling job `id-token: write`
and supply an authorised ECR publishing role.

The publishing role requires permission to upload images
and signatures and retrieve them for verification.

Cosign signs the published digest using GitHub Actions OIDC.
The workflow verifies the signature, signing identity,
repository and commit before completing the publishing job.

Services must use a released workflow version that includes
image signing.

See the [build and push guide](build-and-push.md) for required
permissions, verification checks and retry behaviour.

## 2. Enable automatic development updates

Once the service has been onboarded into GitOps, add the optional
`dev-service` input to the existing `with` block.

```yaml
    with:
      ecr-repository: ${{ vars.ECR_REPOSITORY }}
      aws-role-arn: ${{ vars.ECR_PUBLISH_ROLE_ARN }}
      aws-account-id: ${{ vars.AWS_ACCOUNT_ID }}
      dev-service: ${{ vars.GITOPS_SERVICE }}
```

The service must have an existing development values file at:

```text
services/<service-name>/dev/values.yaml
```

The GitOps Writer credentials and protected `gitops-dev` environment
must be provisioned before enabling this integration.

Following successful image publication, the workflow requests a
development digest update. Production configuration remains unchanged.

Omitting `dev-service` disables automatic development updates.

## 3. Use the published image outputs

The reusable build workflow exposes the following outputs.

| Output | Description |
|---|---|
| `image-uri` | Published image URI including its tag |
| `image-digest` | Immutable SHA256 image digest |
| `digest` | Alias for the published image digest |
| `image-reference` | Complete repository and digest reference |

A dependent job can access these outputs through `needs`.

```yaml
  show-image:
    needs: build-and-push
    if: needs.build-and-push.outputs.image-digest != ''
    runs-on: ubuntu-latest
    permissions: {}

    steps:
      - name: Display published image reference
        env:
          IMAGE_REFERENCE: ${{ needs.build-and-push.outputs.image-reference }}
        run: echo "$IMAGE_REFERENCE"
```

Add this job beneath the existing `jobs` section, alongside
`build-and-push`.

Use the immutable image reference when identifying the exact image
that was tested.

## 4. Promote an image to production

Image promotion is triggered manually from the Golden Path repository.

The promotion workflow requires two inputs.

| Input | Description |
|---|---|
| `service` | Service directory name in GitOps |
| `expected-digest` | Exact SHA256 digest tested in development |

The workflow compares the supplied digest with the current development
digest and stops if they differ.

A successful promotion creates a GitOps pull request containing the
production digest update without rebuilding the container image.

If production already uses the development digest, no pull request
is created.

Follow the [image promotion guide](image-promotion.md) for the complete
promotion, approval, verification and rollback procedure.

## 5. Terraform workflows

The platform provides reusable Terraform workflows for validation,
application and destruction.

| Workflow | Inputs |
|---|---|
| `terraform-validation.yml` | `working-directory`, optional `terraform-version` |
| `terraform-apply.yml` | Optional `working-directory`, `terraform-version`, `plan-run-id` and `plan-artifact-name` |
| `terraform-destroy.yml` | `environment` and `confirmation` |

The default Terraform version for validation and apply is `1.15.0`
in the initial v1 release.

Terraform workflows require the appropriate AWS permissions, repository
configuration and workflow secrets.

The apply workflow requires `TF_PLAN_ENCRYPTION_KEY`. The destroy
workflow requires both `TF_PLAN_ENCRYPTION_KEY` and `PUBLIC_ACCESS_CIDRS`.

Terraform infrastructure changes must follow the platform's existing
plan review and approval process.

Service developers do not need to add Terraform workflows to their
application build configuration.

See the [platform documentation](README.md) for infrastructure
procedures.

## 6. Workflow versioning policy

Service repositories should reference shared workflows using a
published major version tag.

```yaml
uses: team-charlie-coderco1/golden-path/.github/workflows/build-and-push.yml@v1
```

### Version references

| Reference | Behaviour |
|---|---|
| `@v1` | Receives approved backwards-compatible v1 releases |
| `@v1.0.0` | Remains fixed to the initial release by policy |
| `@v2` | Future major version requiring explicit adoption |

Avoid branch references such as `@main` and `@develop` in service
repositories.

### When v1 can move

The `v1` tag may move following review and validation of changes that
remain compatible with existing callers.

Examples include:

- Bug fixes.
- Compatible security updates.
- New optional inputs with backwards-compatible defaults.
- Additional outputs that preserve existing behaviour.

Existing callers must continue to work without modifying their
workflow configuration.

### When a new major version is required

Publish a new major version when a change would break an existing
caller or require changes to its configuration.

Examples include:

- Removing or renaming existing inputs or outputs.
- Introducing a new mandatory input.
- Requiring additional permissions or secrets from existing callers.
- Changing existing deployment behaviour incompatibly.

Existing major version tags must remain available during migration.

### Release process

1. Merge reviewed changes through the normal platform promotion process.
2. Verify the approved main commit and successful workflow checks.
3. Create a new fixed semantic version tag.
4. Publish release notes describing the changes.
5. Move the major version tag only after backwards compatibility has
   been verified.
6. Validate the release from a consuming service repository.

Merging changes into main alone does not move a published version tag.

Third-party GitHub Actions remain pinned to full commit SHAs with
release version comments in accordance with the platform security
policy.

## 7. Troubleshooting

| Problem | Resolution |
|---|---|
| Reusable workflow cannot be found | Verify the repository name, workflow path and published version tag |
| Referenced version does not exist | Select a published version from the release page |
| Workflow is not reusable | Confirm the target workflow declares `workflow_call` |
| AWS authentication fails | Verify OIDC permissions and IAM role trust |
| Image publication fails | Verify the ECR repository, AWS account and publishing permissions |
| Development update is skipped | Verify the optional `dev-service` input and publication result |
| Existing service does not receive a change from main | Check whether a compatible release has been published under its major version tag |

List published workflow tags using:

```bash
git ls-remote --tags \
  https://github.com/team-charlie-coderco1/golden-path.git
```

## Related documentation

- [Build and push workflow](build-and-push.md)
- [Image promotion](image-promotion.md)
- [Platform documentation](README.md)
- [Published releases](https://github.com/team-charlie-coderco1/golden-path/releases)
