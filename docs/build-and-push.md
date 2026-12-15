# Reusable Container Build and Push Workflow

## Purpose

Provides a standard container build and publishing pipeline
for Golden Path service repositories.

Workflow: .github/workflows/build-and-push.yml

## Inputs

| Input | Required | Description |
|---|---|---|
| ecr-repository | Yes | Existing ECR repository name |
| aws-role-arn | Yes | Authorised ECR publishing role |
| aws-account-id | Yes | Expected AWS account ID |

## Outputs

| Output | Description |
|---|---|
| image-uri | Tagged image URI |
| image-digest | Registry image digest |
| image-reference | Immutable digest-pinned image reference |

Downstream deployment automation should consume
image-reference to deploy the exact published image.

## Build defaults

- AWS region: eu-west-2
- Target platform: linux/amd64
- Dockerfile: repository root
- Build context: repository root
- Runner: ubuntu-latest

Publishing is restricted to push and workflow_dispatch
events on the calling repository's main branch.

## Image tagging

Images use the following tag format:

    <commit-sha>-<run-id>-<run-attempt>

This prevents tag collisions when workflows are rerun
against immutable ECR repositories.

## AWS prerequisites

The service must have an existing ECR repository and an
authorised publishing role.

The role must trust the calling repository's GitHub OIDC
identity and restrict image publishing to the authorised
ECR repository.

Required ECR permissions:

Account-level permission:
- ecr:GetAuthorizationToken

Repository-scoped permissions:
- ecr:BatchCheckLayerAvailability
- ecr:InitiateLayerUpload
- ecr:UploadLayerPart
- ecr:CompleteLayerUpload
- ecr:PutImage
- ecr:DescribeImages

Do not reuse Terraform plan or apply roles.

The caller must grant contents: read and id-token: write.
No long-lived AWS access keys are required.

## Security

Third-party actions are pinned to full commit SHAs.

TEAMCHARLI-42 must add the vulnerability scan gate and
SBOM generation before this workflow is used for
production deployment.

ECR scan-on-push is not a replacement for a blocking
vulnerability scan gate.

## Validation

Run:

    actionlint .github/workflows/build-and-push.yml

Inspect pinned actions:

    grep -n 'uses:' .github/workflows/build-and-push.yml

Full integration verification requires a service caller,
an authorised publishing role and an existing ECR
repository.

A successful run must publish an image and report its
registry digest.


## Job isolation

The workflow separates building from publishing.

The build job has read-only repository access and no
OIDC permission. It builds the container image and
uploads it as a temporary GitHub Actions artifact.

The publish job depends on the successful build job.
It downloads the exact artifact by ID, loads the image,
authenticates using OIDC and publishes to ECR.

The container image is built once, not rebuilt during
publishing. Temporary image artifacts expire after one day.

The vulnerability scan gate must run in the build job
before the container image is uploaded for publishing.

The publish job consumes the original image tag from
the build job. If publishing fails before the image
is pushed, it can be retried using the original artifact
while that artifact remains available.

If the image was already pushed to immutable ECR before
a later step failed, rerun all jobs to generate a new tag.

## Service repository usage

Create `.github/workflows/build.yml` in the service
repository:

```yaml
name: Build and Publish

on:
  push:
    branches: [main]
  workflow_dispatch:

permissions: {}

jobs:
  build:
    permissions:
      contents: read
      id-token: write

    uses: team-charlie-coderco1/golden-path/.github/workflows/build-and-push.yml@v1

    with:
      ecr-repository: ${{ vars.ECR_REPOSITORY }}
      aws-role-arn: ${{ vars.ECR_PUBLISH_ROLE_ARN }}
      aws-account-id: ${{ vars.AWS_ACCOUNT_ID }}
```

Configure the following GitHub Actions repository variables:

| Variable | Description |
|---|---|
| ECR_REPOSITORY | Provisioned service ECR repository name |
| ECR_PUBLISH_ROLE_ARN | Dedicated service publishing role ARN |
| AWS_ACCOUNT_ID | Target AWS account ID |

The example assumes the reusable workflow has been released
under the v1 tag. Until that release exists, use an approved
full commit SHA containing the workflow.

The central repository must also permit reusable workflow
access from the calling service repository.

Downstream jobs can consume the immutable image reference
using `${{ needs.build.outputs.image-reference }}` after
declaring `needs: build`.

## Current validation status

Completed:

- Workflow syntax validation using actionlint.
- Full commit SHA pinning verification for all external actions.
- Local Linux AMD64 Go container build and execution.
- HTTP 200 responses from health and readiness endpoints.
- Non-root container execution verification.
- Architecture compatibility with the configured EKS instance types.

Outstanding:

- Live GitHub Actions artifact upload and download.
- Live AWS OIDC role assumption.
- Image publishing to ECR.
- End-to-end verification of the returned registry digest.

Live artifact transfer and ECR publishing have not yet been
tested as part of an end-to-end workflow run.

Full integration testing requires a provisioned service ECR
repository, a dedicated publishing role with the appropriate
OIDC trust policy and permissions, and an authorised service
repository caller.

Static validation and local container testing do not constitute
successful end-to-end integration testing.
