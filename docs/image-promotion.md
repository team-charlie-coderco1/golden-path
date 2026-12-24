# Developer Guide: Image Promotion

## Overview

Golden Path uses a build-once, promote-many deployment model.

Container images are built once, published to Amazon ECR and
identified by an immutable SHA256 digest.

Once a service has been tested in development, the same image
digest is promoted to production through a GitOps pull request.

Promotion does not rebuild or republish the container image.

Workflow: `.github/workflows/promote-image.yml`

Tracking ticket: PRM-01.

## Contents

1. [How promotion works](#1-how-promotion-works)
2. [Prerequisites](#2-prerequisites)
3. [Environment configuration](#3-environment-configuration)
4. [Verify the development deployment](#4-verify-the-development-deployment)
5. [Promote a service](#5-promote-a-service)
6. [Review the promotion pull request](#6-review-the-promotion-pull-request)
7. [Verify production](#7-verify-production)
8. [Compare running image IDs](#8-compare-running-image-ids)
9. [Rollback](#9-rollback)
10. [Troubleshooting](#10-troubleshooting)

## 1. How promotion works

```text
Application source code
         |
         v
Reusable build-and-push workflow
         |
         v
Amazon ECR
         |
         v
Development image digest recorded in GitOps
         |
         v
Argo CD deploys to dev
         |
         v
Developer validates the service
         |
         v
Promote Image workflow
         |
         v
Production GitOps pull request
         |
         v
Independent review and approval
         |
         v
Merge into GitOps main
         |
         v
Argo CD deploys to prod
```

The platform uses two repositories for promotion.

| Repository | Responsibility |
|---|---|
| golden-path | Build workflows and image promotion automation |
| golden-path-gitops | Environment configuration and Argo CD deployments |

The promotion workflow reads the development image digest
from the GitOps repository and proposes a production update.

Argo CD reconciles the production deployment following the
merge of the approved GitOps pull request.

## 2. Prerequisites

### Initial service deployment

The promotion workflow assumes that the service has already been onboarded and both environment-specific values files contain valid image digests.

Initial digest population is an onboarding dependency and must be completed before Argo CD reconciles the service configuration.

Subsequent successful builds update the development digest, while production promotions copy the tested development digest through an approved pull request.

The shared Helm chart deliberately rejects missing or invalid digests to prevent incomplete deployment configurations.

Before requesting promotion, confirm the following:

- The service has been onboarded to Golden Path.
- The container image is available in the image registry.
- The intended image has been deployed and tested in dev.
- Development and production values files exist.
- Both environments reference the same image repository.
- The development Application is Synced and Healthy.
- The promotion workflow is available on the main branch.
- The developer has permission to run the workflow.

The platform must also have the environment-specific
ApplicationSet configured and Argo CD connected to GitOps.

Developers do not need local AWS credentials, Docker or
Terraform to trigger a promotion.

Optional command-line verification requires authorised
Kubernetes access.

## 3. Environment configuration

Each service has separate development and production values
files in the golden-path-gitops repository.

Example using the `whoami` service:

```text
services/
└── whoami/
    ├── dev/
    │   └── values.yaml
    └── prod/
        └── values.yaml
```

The ApplicationSet creates a separate Argo CD Application
for each environment.

| Environment | Application | Namespace |
|---|---|---|
| Development | whoami-dev | dev |
| Production | whoami-prod | prod |

Both environments use the shared Helm chart in
`charts/service/`.

### Image configuration

Example:

```yaml
image:
  repository: traefik/whoami
  tag: v1.10.3
  digest: sha256:43a68d10b9dfcfc3ffbfe4dd42100dc9aeaf29b3a5636c856337a5940f1b4f1c
```

The shared Helm chart renders the container image using:

```text
<repository>@sha256:<digest>
```

The digest determines the image Kubernetes runs.

The tag is used for version metadata. A digest-only promotion
does not update that metadata, so use the digest to verify
the deployed image.

Promotion preserves existing production configuration,
including resource limits, replica counts, environment
variables and health checks.

## 4. Verify the development deployment

Before promoting, confirm that the intended development
image is healthy and has passed application testing.

### Argo CD

1. Open the Argo CD dashboard.
2. Select the `<service>-dev` Application.
3. Confirm the sync status is `Synced`.
4. Confirm the health status is `Healthy`.
5. Record the tested image digest.
6. Complete the required application tests.

### Kubernetes verification

The following commands are optional and require authorised
cluster access.

Set the service name:

```bash
SERVICE=whoami
```

Confirm the Kubernetes context:

```bash
kubectl config current-context
```

Check both namespaces:

```bash
kubectl get ns dev prod
```

Check the development deployment:

```bash
kubectl get deployment "$SERVICE-dev" -n dev
```

Wait for the rollout to complete:

```bash
kubectl rollout status deployment/"$SERVICE-dev" \
  -n dev \
  --timeout=180s
```

Check the development pods:

```bash
kubectl get pods -n dev \
  -l "app.kubernetes.io/instance=$SERVICE-dev"
```

Verify the configured image:

```bash
kubectl get deployment "$SERVICE-dev" -n dev \
  -o jsonpath='{.spec.template.spec.containers[?(@.name=="app")].image}{"\n"}'
```

For the whoami example, verify the health endpoint:

```bash
curl --fail https://whoami-dev.linkly-platform.click/health
```

Other applications may use different health paths.
Check the service values file before testing.

Do not promote an unhealthy or untested deployment.

## 5. Promote a service

### Using GitHub Actions

1. Open the [golden-path repository](https://github.com/team-charlie-coderco1/golden-path).
2. Select **Actions**.
3. Select **Promote Image**.
4. Select **Run workflow**.
5. Select the `main` branch.
6. Enter the service name.
7. Enter the exact SHA256 digest recorded when testing in dev.
8. Select **Run workflow**.

Example inputs:

| Input | Value |
|---|---|
| Branch | main |
| Service name | whoami |
| Expected digest | SHA256 digest of the image tested in dev |

The service name must match the directory name in the
GitOps repository.

### Using the GitHub CLI

Alternatively, trigger the workflow using an authenticated
GitHub CLI session:

```bash
printf 'Enter the digest recorded during development testing: '
read -r EXPECTED_DIGEST

gh workflow run promote-image.yml \
  --repo team-charlie-coderco1/golden-path \
  --ref main \
  -f service=whoami \
  -f expected-digest="$EXPECTED_DIGEST"
```

View recent promotion runs:

```bash
gh run list \
  --repo team-charlie-coderco1/golden-path \
  --workflow promote-image.yml \
  --limit 5
```

### Workflow behaviour

The workflow performs the following checks:

1. Authenticates using a short-lived GitHub App token.
2. Checks out the GitOps main branch.
3. Validates the service name and checks that the current dev digest matches the expected tested digest.
4. Checks both environment values files exist.
5. Confirms both environments use the same image repository.
6. Validates both SHA256 digests.
7. Compares the development and production digests.
8. Updates the production digest.
9. Verifies that exactly one file and one line changed.
10. Creates a promotion pull request.

The workflow reads the current development digest directly
from GitOps. Developers cannot supply an arbitrary image
digest through the workflow inputs.

Confirm that the proposed digest still matches the image
that was tested.

### Duplicate promotions

If production already references the development digest,
the workflow reports:

```text
Prod already uses the dev digest
```

The workflow completes without creating another pull request.

Check for an existing open promotion pull request before
rerunning a promotion that has not yet been merged.

## 6. Review the promotion pull request

Open the [GitOps pull requests](https://github.com/team-charlie-coderco1/golden-path-gitops/pulls).

The generated pull request follows this naming convention:

```text
Promote <service> to prod
```

Example:

```text
Promote whoami to prod
```

### Expected changes

Only the production values file should change:

```text
services/whoami/prod/values.yaml
```

Expected diff, using abbreviated digest placeholders:

```diff
 image:
   repository: traefik/whoami
   tag: v1.10.3
-  digest: sha256:<previous-production-digest>
+  digest: sha256:<tested-development-digest>
```

### Reviewer checklist

- [ ] The correct service is being promoted.
- [ ] Development testing has passed.
- [ ] The proposed digest matches the tested development image.
- [ ] Only the production values file has changed.
- [ ] Only the image digest has changed.
- [ ] No unrelated configuration has changed.
- [ ] Required pull request checks have passed.

### Approval requirements

An independent team member must review and approve the
promotion before it is merged.

The developer requesting the promotion must not approve
their own request, including when the GitHub App creates
the pull request.

If the proposed digest changes following review, obtain
a new approval.

### Merge

Merge the approved pull request into the GitOps main branch.

Argo CD detects the configuration change and automatically
reconciles the production deployment.

Do not deploy application images manually using
`kubectl set image`, `helm upgrade` or direct cluster edits.

## 7. Verify production

### Argo CD

Open the production Application, for example `whoami-prod`.

Confirm the following:

| Check | Expected result |
|---|---|
| Sync status | Synced |
| Health status | Healthy |
| Namespace | prod |
| Image digest | Matches the approved promotion |
| Deployment | All desired replicas available |

### Kubernetes

Set the service name:

```bash
SERVICE=whoami
```

Wait for the production rollout:

```bash
kubectl rollout status deployment/"$SERVICE-prod" \
  -n prod \
  --timeout=180s
```

Check the production pods:

```bash
kubectl get pods -n prod \
  -l "app.kubernetes.io/instance=$SERVICE-prod"
```

Verify the configured production image:

```bash
kubectl get deployment "$SERVICE-prod" -n prod \
  -o jsonpath='{.spec.template.spec.containers[?(@.name=="app")].image}{"\n"}'
```

Verify the production health endpoint for whoami:

```bash
curl --fail https://whoami-prod.linkly-platform.click/health
```

Check both Argo CD Applications:

```bash
kubectl get applications.argoproj.io \
  -n argocd \
  "$SERVICE-dev" "$SERVICE-prod" \
  -o custom-columns='NAME:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status'
```

Expected output:

```text
NAME          SYNC     HEALTH
whoami-dev    Synced   Healthy
whoami-prod   Synced   Healthy
```

## 8. Compare running image IDs

Verify that development and production are running the same
container image after promotion.

```bash
SERVICE=whoami

for ENV in dev prod; do
  echo "=== $ENV ==="

  kubectl get pods -n "$ENV" \
    -l "app.kubernetes.io/instance=$SERVICE-$ENV" \
    -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{range .status.containerStatuses[?(@.name=="app")]}{.imageID}{"\n"}{end}{end}'
done
```

Expected output format:

```text
=== dev ===
whoami-dev-xxxxx    traefik/whoami@sha256:<digest>
=== prod ===
whoami-prod-xxxxx   traefik/whoami@sha256:<digest>
```

Confirm that:

- Both environments contain running and ready pods.
- All application replicas use the intended image.
- The running image IDs match across both environments.
- The production deployment references the approved digest.

Container runtimes may report image IDs differently from
registry manifest digests. Compare running image IDs
separately from the configured image references.

If dev has already received a newer build, compare production
against the original tested image recorded during promotion.

## 9. Rollback

If the production deployment introduces a problem, restore
the previously working image through GitOps.

1. Locate the merged promotion pull request.
2. Identify the previous working production digest.
3. Confirm the previous image still exists in the registry.
4. Create a revert pull request restoring the previous digest.
5. Check that only the intended production digest changes.
6. Obtain independent approval.
7. Merge the rollback pull request into main.
8. Wait for Argo CD to reconcile the deployment.
9. Verify production health and the restored image ID.

Check for subsequent promotions before reverting an older
change.

Avoid manual Kubernetes rollbacks because Argo CD may
restore the configuration recorded in Git.

## 10. Troubleshooting

| Problem | Resolution |
|---|---|
| Promotion workflow missing | Confirm the workflow exists on main |
| Promotion job skipped | Select the main branch |
| Invalid service name | Check the GitOps service directory |
| Invalid expected image digest | Supply a SHA256 digest containing 64 lowercase hexadecimal characters after the `sha256:` prefix |
| Dev digest has changed since testing | Retest the current development image before requesting promotion |
| Missing values file | Confirm both environments are configured |
| Invalid digest | Check the published image digest |
| Repository mismatch | Correct the environment configuration through a reviewed PR |
| No PR created | Confirm whether production already uses the development digest |
| Single-line validation failure | Check the digest field formatting and indentation |
| GitHub App authentication failure | Contact the platform team |
| Application OutOfSync | Inspect the Argo CD Application events |
| ImagePullBackOff | Verify image availability and registry access |
| Unhealthy deployment | Inspect application logs and health probes |

### Diagnostic commands

Inspect deployment events:

```bash
kubectl describe deployment "$SERVICE-prod" -n prod
```

Inspect pod status:

```bash
kubectl get pods -n prod \
  -l "app.kubernetes.io/instance=$SERVICE-prod"
```

Inspect application logs:

```bash
kubectl logs -n prod \
  -l "app.kubernetes.io/instance=$SERVICE-prod" \
  -c app \
  --tail=100
```

Inspect the Argo CD Application:

```bash
kubectl describe application "$SERVICE-prod" -n argocd
```

Do not share credentials, tokens or sensitive application
logs in public pull requests.

## Related documentation

- [Build and push workflow](build-and-push.md)
- [Architecture decisions](decisions.md)
- [Platform documentation](README.md)
- [GitOps repository](https://github.com/team-charlie-coderco1/golden-path-gitops)
