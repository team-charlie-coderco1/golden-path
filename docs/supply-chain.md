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

## Signing process

### 1. Sign the image in GitHub Actions

The reusable build and push workflow uses Sigstore Cosign and
GitHub Actions OIDC for keyless image signing.

After publishing an image, the workflow compares the digest
reported by Docker with the digest returned by Amazon ECR.

Cosign uses the GitHub Actions identity to obtain a short-lived
signing certificate from Sigstore Fulcio.

The workflow signs the immutable image digest and includes
the calling repository and commit SHA as signed annotations.

This removes the need to store and rotate long-lived signing keys.

### 2. Store the signature in Amazon ECR

Cosign stores the signature alongside the container image
in Amazon ECR.

The signature is associated with the image digest, allowing
verification tools to retrieve it directly from the registry.

The publishing role requires permission to upload and retrieve
the image and its associated signatures.

### 3. Verify the published image

The publishing job retrieves the signature from ECR and checks
the following information.

| Check | Expected value |
|---|---|
| OIDC issuer | GitHub Actions |
| Signing identity | Approved shared build workflow |
| Repository | Calling service repository |
| Commit | Git commit associated with the build |
| Digest | Published image digest |

The publishing job fails if verification is unsuccessful.
This prevents the automatic development digest update.

Existing images are verified without automatically signing
them again.

## Implementation status

| Security control | Status |
|---|---|
| GitHub Actions OIDC authentication | Implemented |
| Immutable ECR image tags | Implemented |
| ECR scan on push | Configured |
| Blocking vulnerability scan gate | Pending TEAMCHARLI-42 |
| Software bill of materials generation | Pending TEAMCHARLI-42 |
| Keyless image signing | In progress under IMG-01 |
| Signature storage and verification | In progress under IMG-01 |
| Integration testing | Pending live validation |

## Implementation effort

The existing reusable workflow, GitHub OIDC authentication
and ECR infrastructure reduce the work required to introduce
image signing.

| Area | Estimated effort |
|---|---|
| Integrating Cosign into the publishing job | Low |
| Configuring ECR permissions | Low |
| Defining trusted signing identities | Medium |
| Implementing signature verification | Medium |
| Integration and failure testing | Medium |

## Risks and mitigations

| Risk | Mitigation |
|---|---|
| Incorrect signing identity configuration | Test trusted and untrusted identities |
| Signature unavailable in ECR | Fail verification and investigate the publishing run |
| Signing service unavailable | Fail the publishing job and investigate before retrying |
| Compromised build workflow | Require code review and pin third-party actions |
| Public signing metadata | Review repository visibility and transparency log requirements |
| Existing unsigned image | Reject the image without automatically signing it |

## Validation

The integration workflow uses a dedicated test ECR repository
and a separate IAM publishing role.

The following scenarios must be tested.

- Successful keyless image signing.
- Signature retrieval from ECR.
- Successful verification of the expected signing identity.
- Rejection of unsigned images.
- Rejection of incorrect signing identities.
- Rejection of incorrect repository annotations.

## Architectural decision

The decision to adopt keyless container image signing is
recorded in [decisions.md](decisions.md).

## Related work

- SPK-03: Container image signing investigation.
- IMG-01: Keyless image signing and verification.
- [Reusable build and push workflow](build-and-push.md).

## References

- [Sigstore Cosign](https://docs.sigstore.dev/cosign/signing/signing_with_containers/)
- [Cosign signature verification](https://docs.sigstore.dev/cosign/verifying/verify/)
- [GitHub Actions OIDC](https://docs.github.com/en/actions/concepts/security/openid-connect)
