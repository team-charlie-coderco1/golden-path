# Container image signing

## Why sign container images?

The platform builds container images through GitHub Actions, publishes
them to Amazon ECR and promotes them between environments using their
image digest.

Signing allows us to verify the identity responsible for signing an
image and confirm that its content matches what was signed.

This provides additional assurance that images originate from an
approved build process.

A valid signature does not guarantee that an image is free from
vulnerabilities. Vulnerability scanning and dependency tracking remain
separate security controls.

## Why sign the digest?

An image tag such as `latest` or `v1.0.0` is a human-readable reference.
Depending on the registry configuration, a tag can be reassigned to
different content.

A digest identifies the exact image manifest.

For example, `orders@sha256:<digest>` identifies a specific image.
Changing the image content changes its digest and invalidates verification
against the original signature.

The platform already uses immutable ECR tags and digest-based promotion.
Signing the digest allows the same signed image to move between development
and production without rebuilding it.

## Proposed implementation

### 1. Sign the image in GitHub Actions

Integrate Sigstore Cosign into the existing
[build and push workflow](../.github/workflows/build-and-push.yml).

Once the image has passed the required security checks and been published
to ECR, Cosign would sign the digest returned by the registry.

Cosign would use GitHub Actions OIDC to obtain a short-lived signing
certificate from Sigstore Fulcio. The signing event would be recorded
in the Rekor transparency log.

This removes the need to store and rotate long-lived signing keys
in GitHub Secrets.

Signing would be restricted to authorised service builds. A signing
failure would prevent the development image digest from being updated
in GitOps.

### 2. Store the signature in Amazon ECR

Cosign would publish the signature alongside the image in ECR using
OCI registry support.

The signature would be associated with the image digest, allowing
verification tools to retrieve it directly from the registry.

ECR permissions and lifecycle policies would need to ensure signatures
remain available for as long as the corresponding images, including
images retained for rollback.

### 3. Verify the signature before production deployment

The existing [image promotion workflow](../.github/workflows/promote-image.yml)
checks that the requested digest matches the image tested in development.

Cosign verification would run after this check and before the production
digest is written to the GitOps repository.

The workflow would verify that:

- The image belongs to an approved ECR repository.
- The signature matches the requested image digest.
- The certificate was issued using GitHub Actions OIDC.
- The signing workflow and calling repository are authorised.

Missing or invalid signatures would block promotion.

The promotion workflow would require read access to ECR through a
dedicated IAM role using GitHub OIDC.

### Kubernetes admission enforcement

Promotion-time verification protects deployments made through the
approved promotion workflow. Direct changes to GitOps or Kubernetes
could bypass this control.

A further improvement would be to introduce Kubernetes admission
policies using Sigstore Policy Controller or Kyverno.

These policies would verify signatures before workloads are admitted
to the cluster, regardless of how deployment was requested.

Both tools should be evaluated for compatibility with the chosen
Cosign version, private ECR authentication and existing workloads.

## Current implementation

| Security control | Status |
|---|---|
| GitHub Actions OIDC authentication | Implemented |
| Immutable ECR image tags | Implemented |
| ECR scan on push | Configured |
| Digest-based image promotion | Implemented |
| Blocking vulnerability scan gate | Pending TEAMCHARLI-42 |
| Software bill of materials (SBOM) generation | Pending TEAMCHARLI-42 |
| Keyless image signing | Not implemented |
| Signature verification during promotion | Not implemented |
| Kubernetes admission enforcement | Not implemented |

A blocking vulnerability scan gate prevents images that fail the
defined security requirements from progressing through the pipeline.

An SBOM records the software components included in an image and
helps identify affected services when new vulnerabilities are discovered.

## Implementation effort

The existing OIDC authentication and digest-based promotion process
reduce the changes required to introduce image signing.

| Area | Estimated effort |
|---|---|
| Integrating Cosign into the build workflow | Low |
| Configuring signature storage in ECR | Low |
| Implementing promotion-time verification | Medium |
| Defining trusted signing identities | Medium |
| Kubernetes admission enforcement | High |
| Testing deployment and rollback behaviour | Medium |

## Risks and rollout

An incorrectly configured verification policy could block legitimate
deployments, prevent rollbacks or interfere with automated cluster
rebuilds.

Signing also depends on the integrity of the build workflow. A
compromised workflow could sign a malicious image using an otherwise
trusted identity.

A phased rollout would reduce these risks.

1. Introduce keyless signing and verify signatures during production promotion.
2. Confirm that unsigned images and images signed by unauthorised
   workflows are rejected.
3. Test promotion and rollback using previously signed images.
4. Introduce admission policies in audit or warning mode for development.
5. Validate a complete platform rebuild before enabling enforcement.

Third-party images and platform components would require separate
trust policies.

## Architectural decision

The decision to adopt keyless image signing and defer Kubernetes
admission enforcement is recorded in [decisions.md](decisions.md).

## References

- [Sigstore Cosign](https://docs.sigstore.dev/cosign/signing/signing_with_containers/)
- [Cosign signature verification](https://docs.sigstore.dev/cosign/verifying/verify/)
- [Sigstore Policy Controller](https://docs.sigstore.dev/policy-controller/overview/)
- [Kyverno image verification](https://kyverno.io/docs/policy-types/image-validating-policy/)
- [Build and push workflow](build-and-push.md)
- [Image promotion](image-promotion.md)
