# Reusable Container Build and Push Workflow

## Purpose

Provides a standard, secure and repeatable container build
and publishing pipeline for Golden Path service repositories.

Workflow: `.github/workflows/build-and-push.yml`

Tracking tickets: TEAMCHARLI-41, TEAMCHARLI-42 (CI-09) and IMG-01.

## Inputs

| Input | Required | Description |
|---|---|---|
| ecr-repository | Yes | Existing ECR repository name |
| aws-role-arn | Yes | Authorised ECR publishing role |
| aws-account-id | Yes | Expected AWS account ID |

All three inputs must be supplied by the caller.
Valid publishing values are required for generated service
repositories when publishing to ECR.

Template repositories may supply empty publishing values
because publishing-specific validation is skipped.

## Outputs

| Output | Description |
|---|---|
| image-uri | Tagged ECR image URI |
| digest | Published registry image digest |
| image-digest | Backwards-compatible alias for digest |
| image-reference | Immutable digest-pinned image reference |

Both digest and image-digest return the same registry digest.

Downstream deployment automation should consume
image-reference to deploy the exact published image.

Publishing outputs are unavailable when the publish job
is skipped, including pull request builds and template
repository builds.

## Build defaults

- AWS region: eu-west-2
- Target platform: linux/amd64
- Dockerfile: repository root
- Build context: repository root
- Runner: ubuntu-latest
- Builder: Docker BuildKit using Docker Buildx
- Cache backend: GitHub Actions cache
- Job timeout: 20 minutes per job

## Workflow triggers

| Repository | Event | Build | Publish to ECR |
|---|---|---|---|
| Template | Pull request | Yes | No |
| Template | Push to main | Yes | No |
| Generated service | Pull request | Yes | No |
| Generated service | Push to main | Yes | Yes, after successful build |
| Any | Push to another branch | No | No |
| Any | Manual workflow dispatch | No | No |

The calling service repository must configure the relevant
pull request and push triggers.

Pull request builds validate the container without assuming
an AWS role or publishing an image.

Every built image is saved and scanned locally.
AWS publishing input validation, image artifact upload and
publication remain restricted to eligible non-template main pushes.

All four conditions check github.event.repository.is_template.
An explicit repository identity check also excludes
team-charlie-coderco1/golden-path-go-template if the event
payload does not contain template metadata.

The explicit identity check protects the named Go template;
it is not a universal template discovery mechanism.

The reusable workflow still requires all declared inputs.

A failed build prevents the dependent publish job from running.

## Image tagging

Images are tagged using the exact Git commit SHA:

    <commit-sha>

Example:

    <repository-uri>:<40-character-commit-sha>

The workflow does not publish a latest tag.

Service ECR repositories must have tag immutability enabled
to prevent an existing commit tag from being overwritten.

Downstream deployment automation should use the immutable
digest-pinned image reference:

    <repository-uri>@sha256:<digest>

## Idempotency and retries

Before publishing, the workflow checks whether the commit
SHA tag already exists in ECR.

If the image exists:

- Skip the Docker push.
- Retrieve the existing registry digest.
- Verify the existing image signature.
- Return the tagged URI and digest-pinned reference.

If ECR explicitly returns ImageNotFoundException:

- Tag the locally built image.
- Push the image to the authorised ECR repository.
- Retrieve and validate the published registry digest.
- Sign the digest and verify the resulting signature.

Other AWS errors, including access denied, missing repositories
and connectivity failures, cause the workflow to fail safely.

An unknown registry state must not be treated as evidence
that an image does not exist.

The returned digest must match the expected SHA-256 format.

Repeated successful runs for the same commit reuse the
existing published image while its tag remains in ECR.

The build job may still execute again during a full rerun.
Idempotency applies to publishing, not to skipping all
build work.

## Image signing

The publishing workflow uses Sigstore Cosign and GitHub Actions
OIDC to sign container images without storing long-lived signing keys.

### How signing works

1. Push the container image to the authorised ECR repository.
2. Compare the Docker push digest with the digest returned by ECR.
3. Sign the matching digest using Cosign.
4. Store the signature alongside the image in ECR.
5. Retrieve and verify the signature before completing the publishing job.

Each signature includes the calling repository and Git commit SHA.

### Verification

| Check | Expected value |
|---|---|
| OIDC issuer | GitHub Actions |
| Signing identity | Approved Golden Path build workflow |
| Repository annotation | Calling service repository |
| Commit annotation | Git commit associated with the build |
| Image digest | Published ECR image digest |

A verification failure stops the publishing job and prevents
the automatic development digest update.

### Retries

When an image already exists for the same commit, the workflow
retrieves its digest and verifies the existing signature.

It does not overwrite the immutable tag or automatically sign
an existing unsigned image.

If publishing succeeds but signing fails, investigate the
original workflow run before attempting recovery.

### Image signing validation

Keyless image signing was tested against an isolated Amazon ECR
repository using GitHub Actions OIDC and Cosign.

| Scenario | Result |
|---|---|
| Unsigned image | Rejected |
| Incorrect signing identity | Rejected |
| Incorrect repository annotation | Rejected |
| Signed image with the expected identity and annotations | Verified |

The shared build and push workflow was also tested using a service
repository. The workflow built the container image, published it to
ECR, signed the digest and verified the signature successfully.

Validation evidence:

- [Image signing and rejection tests](https://github.com/team-charlie-coderco1/golden-path/actions/runs/52546668456)
- [Service image build, publication and verification](https://github.com/team-charlie-coderco1/demo/actions/runs/52390072763)

### Related work

- [SPK-03: Image signing strategy](https://github.com/team-charlie-coderco1/golden-path/pull/118)
- IMG-01: Keyless image signing and verification.

## Concurrency

The publish job uses a concurrency group containing:

- AWS account ID
- ECR repository name
- Git commit SHA

This prevents overlapping publish jobs in the same calling
repository and concurrency group.

An active publish job is not cancelled by a newer run.

GitHub Actions concurrency is repository-scoped and does
not provide a global lock across different repositories.

Pending jobs may be replaced by newer pending jobs under
the default GitHub Actions concurrency behaviour.

ECR tag immutability remains an independent protection
against overwriting existing image tags.

## Build caching

The workflow uses Docker BuildKit with the GitHub Actions
cache backend.

Cache configuration:

- cache-from: imports previously cached build layers.
- cache-to: exports reusable build layers.
- mode=max: includes intermediate build layers.
- scope: service-build followed by the ECR repository name.

Cache access is subject to GitHub Actions repository and
branch cache visibility rules.

Unchanged build layers may be reused across workflow runs.
Changed inputs invalidate affected layers and require
the relevant build work to execute again.

Caching improves build performance but does not inherently
reduce the final container image size.

The build action uses load: true and push: false.

This makes the completed image available to the local
Docker engine without publishing it to a registry.

No AWS credentials are required for the build cache.

Do not include credentials, tokens or other sensitive
information in Docker build layers or cached content.

### Performance target

TEAMCHARLI-41 requires a Go template workflow run to
complete in under five minutes with a warm cache.

| Measurement | Result |
|---|---|
| Cold-cache workflow duration | Pending |
| Warm-cache workflow duration | Pending |
| Warm-cache target | Under 5 minutes |
| Target verified | No |

Record measured GitHub Actions workflow durations in the
README after integration testing.

Local mock test execution time is not a measurement of
container build or publishing performance.

## AWS prerequisites

The service must have an existing immutable ECR repository
and a dedicated authorised publishing role.

The role must trust the calling repository's GitHub OIDC
identity for the authorised publishing branch.

Publishing roles must trust only their authorised generated
service repository identities, not template repositories.

The role must restrict image publishing to the service's
own ECR repository.

Required ECR permissions for the implemented publishing flow:

Account-level permission:

- ecr:GetAuthorizationToken

Repository-scoped permissions:

- ecr:BatchCheckLayerAvailability
- ecr:InitiateLayerUpload
- ecr:UploadLayerPart
- ecr:CompleteLayerUpload
- ecr:PutImage
- ecr:DescribeImages
- ecr:BatchGetImage
- ecr:GetDownloadUrlForLayer

The final IAM policy must be verified through integration
testing, including negative authorisation tests.

Do not reuse Terraform plan or apply roles.

The caller must grant contents: read and id-token: write.

No long-lived AWS access keys are required.

## Security

Third-party actions are pinned to full commit SHAs.

The workflow grants permissions at job level:

- Build job: contents: read.
- Publish job: id-token: write.

The build job does not receive AWS credentials.

Template publishing guards control workflow behaviour and
prevent unintended publishing operations. They are not an
AWS authorisation boundary.

The actual authorisation boundary is the AWS OIDC role
trust policy and service-specific IAM permissions.
A caller that bypasses the workflow guards must still
be denied AWS access unless its identity is authorised.

The publish job uses GitHub OIDC to obtain temporary AWS
credentials and validates the expected AWS account.

TEAMCHARLI-42 implements the blocking vulnerability scan gate
and CycloneDX SBOM generation. Live integration validation
remains outstanding.

ECR scan-on-push is not a replacement for a blocking
vulnerability scan gate.

## CI-09: Vulnerability scanning and SBOMs

### Security policy

Trivy action v0.36.0 is pinned to commit
ed142fd0673e97e23eac54620cfb913e5ce36c25.
The scanner version is fixed at v0.77.0.

All vulnerability severities are reported, including unfixed
findings. CRITICAL findings block the pipeline. HIGH and lower
findings are reported without blocking. Scanner errors, invalid
reports and image identity mismatches fail closed.

### Artifact integrity

The workflow saves the image once and independently calculates
its configuration digest and archive checksum. Trivy scans that
same archive, and the SBOM is generated from its scan report.

Before publishing, both archive and SBOM checksums are verified.
The ECR manifest is checked against its registry digest and
the scanned configuration digest before publishing outputs
are released to GitOps.

### SBOM retrieval

Scan reports are retained for 30 days and SBOMs for 90 days.

Published SBOM artifacts use the name sbom-sha256-REGISTRY_DIGEST.
The filename has the same digest-based name and .cdx.json extension.

Given the deployed digest and service repository, search:

    SERVICE_REPO=owner/service-repository
    DIGEST=sha256:REPLACE_WITH_REGISTRY_DIGEST
    ARTIFACT="sbom-${DIGEST/:/-}"

    gh api -X GET "repos/$SERVICE_REPO/actions/artifacts" -f name="$ARTIFACT" --jq '.artifacts[] | select(.expired == false) | {name,id,run_id:.workflow_run.id}'

Download the matching artifact:

    gh run download RUN_ID --repo "$SERVICE_REPO" --name "$ARTIFACT"

The two-minute retrieval target is pending live validation.

### Exception governance

The central security/.trivyignore file initially contains no
approved exceptions. Each entry requires a preceding comment:

    # date: YYYY-MM-DD | reason: Specific justification

The validator rejects missing metadata, invalid dates, future
dates, duplicate IDs and wildcard entries.

GitHub rulesets for develop and main require one approving
review and dismiss stale approvals after pushes.
Ruleset bypass permissions and mandatory status-check
enforcement remain to be confirmed.

### Validation evidence

- 45 automated tests passed.
- Go image: zero critical findings; gate passed.
- Debian image: 17 critical findings; gate blocked.
- Database unavailable: scanner failed closed.
- Go SBOM: three components.
- Debian SBOM: 84 OS packages.
- Warm-cache scans: Go 0.730s; Debian 1.099s.

GitHub Actions integration tests:

- [Positive Go test](https://github.com/team-charlie-coderco1/golden-path-go-template/actions/runs/52624465127):
  zero CRITICAL findings, successful gate and downloadable CycloneDX SBOM.
- [Negative Debian test](https://github.com/team-charlie-coderco1/golden-path-go-template/actions/runs/52624899316):
  17 CRITICAL findings, policy gate failed with exit code 1.
- The failed build retained its vulnerability report.
- ECR publication and GitOps jobs were skipped.
- Go scan action and policy evaluation took approximately 11 seconds.
- Complete successful Go workflow took 49 seconds.

Both tests called the reusable workflow at commit
391201e9ca579dfb4d37edb5ddc71f39a7628995.

These were pull-request tests. Live ECR publication,
GitOps safeguards on the publishing path, incremental build
overhead and registry-digest SBOM retrieval remain outstanding.

## Job isolation

The workflow separates building from publishing.

The build job checks out the calling service repository
and builds the container using Docker BuildKit.

Every built image is saved locally before scanning.
Only publishing-eligible builds upload the scanned image archive.
Pull request and template builds generate scan reports and SBOMs
without publishing the image.

The publish job depends on the successful build job.

It downloads the exact artifact by ID, loads the image,
authenticates using OIDC and checks whether the image
already exists before publishing.

The container image is built once within a workflow run,
not rebuilt during the publish job.

Temporary image artifacts expire after one day.

The vulnerability scan gate runs in the build job
before the image is uploaded for publishing.

The publish job consumes the original image tag from
the build job.

A failed publish job may be retried using the original
artifact while that artifact remains available.

If the artifact has expired, rerun all jobs.

A full rerun for the same commit retains the same image
tag and reuses the existing registry digest if the image
has already been published.

## Service repository usage

Create `.github/workflows/build.yml` in the service
repository:

```yaml
name: Build and Publish

on:
  pull_request:
    branches: [main]
  push:
    branches: [main]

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

The example assumes the updated reusable workflow has
been released under the v1 tag.

Until an approved release exists containing these changes,
use an approved full commit SHA containing the workflow.

Do not reference a mutable development branch.

The central repository must also permit reusable workflow
access from the calling service repository.

Downstream jobs can consume the registry digest using:

    ${{ needs.build.outputs.digest }}

The immutable image reference is available using:

    ${{ needs.build.outputs.image-reference }}

Downstream jobs must declare needs: build and ensure
that publishing succeeded before consuming these outputs.

Deployment jobs must not run for pull request builds.

## Local validation

Validate workflow syntax:

```bash
actionlint .github/workflows/build-and-push.yml
```

Inspect pinned actions:

```bash
grep -n 'uses:' .github/workflows/build-and-push.yml
```

Check whitespace:

```bash
git diff --check
```

Run automated behavioural tests:

```bash
python3 tests/test_build_and_push.py
```

The tests require Python 3 and Bash.

No additional Python packages, AWS credentials or running
Docker daemon are required.

The test suite extracts the publishing shell script from
the workflow and executes it with temporary mocked AWS
and Docker commands.

The extraction depends on the current workflow formatting.

## Behavioural test results

Local test execution on 17 December 2026:

- Tests executed: 8
- Tests passed: 8
- Tests failed: 0
- Execution time: 1.788 seconds

| Test scenario | Result |
|---|---|
| Existing image skips push | PASS |
| Missing image pushes once | PASS |
| AWS access denied fails safely | PASS |
| Missing repository fails safely | PASS |
| Network failure fails safely | PASS |
| Invalid digest rejected | PASS |
| Docker push failure handled | PASS |
| Repeated execution is idempotent | PASS |

The tests verify publishing logic against simulated
dependency responses.

They do not interact with live AWS infrastructure.

## Current validation status

Completed:

- Workflow syntax validation using actionlint.
- Git whitespace validation.
- Full commit SHA pinning verification for third-party actions.
- Local Linux AMD64 Go container build and execution.
- HTTP 200 responses from health and readiness endpoints.
- Non-root container execution verification.
- Architecture compatibility with the configured EKS instance types.
- Eight automated publishing behaviour tests.
- Static review of all four template publishing guards
  introduced for TEAMCHARLI-52.
- Existing publishing regression tests passed after the
  template guard changes (8/8).

The local container checks were performed separately
from the reusable GitHub Actions workflow.

Outstanding:

- Live template repository main build with publishing skipped.
- Live generated service main build with successful publishing.
- Live verification of template event metadata behaviour.
- Live service repository invocation.
- Live GitHub Actions artifact upload and download.
- Live AWS OIDC role assumption.
- Service-specific IAM isolation and negative access tests.
- Verification of ECR tag immutability.
- Successful image publishing with an exact commit SHA tag.
- Live rerun verification with the same registry digest.
- Concurrent publishing behaviour.
- End-to-end verification of reusable workflow outputs.
- Successful pull request build without ECR publishing.
- Broken Dockerfile test with no ECR changes.
- BuildKit cache import and export verification.
- Warm-cache workflow performance benchmark.
- Recording measured performance in the README.

Full integration testing requires a provisioned service ECR
repository, a dedicated publishing role with the appropriate
OIDC trust policy and permissions, and an authorised service
repository caller.

Static validation, local container testing and mocked
behavioural testing do not constitute successful end-to-end
integration testing.

TEAMCHARLI-41 must remain open until its outstanding
acceptance criteria have been verified.
