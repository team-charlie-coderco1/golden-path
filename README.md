# Linkly Golden Path

Golden Path gives Linkly’s teams one place to request a Go or Python service, review its AWS resources and follow it into development and production.

The target for a new web service is **a working HTTPS endpoint and a Grafana dashboard within 30 minutes** of submitting the request, including review time.

[Request a service](https://github.com/team-charlie-coderco1/golden-path/issues/new?template=new-service.yml) · [Platform setup](docs/README.md) · [GitOps repository](https://github.com/team-charlie-coderco1/golden-path-gitops) · [Architecture decisions](docs/decisions.md) · [Project brief](BRIEF.md)

## Architecture

[![Linkly architecture showing the developer request, container build, GitOps deployment and AWS infrastructure across three availability zones](images/golden-path-architecture.png)](images/golden-path-architecture.png)

[View the full-size diagram](images/golden-path-architecture.png)

This repository manages AWS infrastructure, service requests and shared GitHub Actions workflows. The [GitOps repository](https://github.com/team-charlie-coderco1/golden-path-gitops) holds the Helm chart and environment values that Argo CD deploys to Amazon EKS in London.

## Request a service

Organisation members can open a [New service issue](https://github.com/team-charlie-coderco1/golden-path/issues/new?template=new-service.yml). Choose a unique name, the squad responsible for it, a language, a workload type and any AWS resources it needs.

Here’s how the payments squad could request an orders API.

| Field | Example | Options |
|---|---|---|
| Service name | `orders-api` | 3–30 lowercase letters, digits or hyphens. Start with a letter and end with a letter or digit. |
| Squad | `payments` | The team responsible for the service |
| Language | Go | Go or Python |
| Workload | Web service | Web service or Worker |
| AWS needs | S3 bucket | No additional resources, an S3 bucket or an SQS queue |

Choose **Web service** for an HTTP endpoint. Choose **Worker** for background processing. A worker does not need a public hostname.

### What happens after submission

1. The front door validates the request and records progress in DynamoDB. A lease prevents concurrent requests for the same service from creating duplicate work.
2. With repository creation enabled, the GitHub App creates the service repository from the [Go](https://github.com/team-charlie-coderco1/golden-path-go-template) or [Python](https://github.com/team-charlie-coderco1/golden-path-python-template) template.
3. The workflow opens a GitOps pull request with development and production values for the shared Helm chart.
4. With Terraform requests enabled, the workflow opens a shared infrastructure PR for the service’s ECR repository and publishing role. A bucket or queue request also creates separate infrastructure PRs for development and production.
5. A second engineer reviews the plans. Approved infrastructure changes are applied when promoted to `main`. Argo CD reconciles merged GitOps changes into the cluster.

Follow the links on the issue to review the generated changes. If a step fails, inspect the [workflow run](https://github.com/team-charlie-coderco1/golden-path/actions) and retry the same request after correcting the cause. The workflow checks existing work before continuing.

Platform operators can also run [Front door](https://github.com/team-charlie-coderco1/golden-path/actions/workflows/front-door.yml) from `main`. The repository variables `CREATE_REPO` and `TERRAFORM_PRS` control repository creation and infrastructure PRs respectively.

## How the platform works

| Component | Responsibility |
|---|---|
| GitHub Actions and Terraform | Validate requests, publish plans for review and apply approved infrastructure changes. GitHub obtains temporary AWS credentials through OIDC. |
| Amazon VPC and EKS | Run development and production workloads in separate namespaces on private worker nodes across three availability zones in `eu-west-2`. A regional NAT gateway provides outbound access. |
| AWS CodeBuild | Reach the Kubernetes API from the VPC to bootstrap Argo CD and remove Kubernetes resources during teardown. |
| Argo CD and Helm | Generate service applications from GitOps configuration and reconcile the shared chart with each environment’s values. |
| Route 53, ExternalDNS, Traefik and cert-manager | Publish service DNS records, route traffic through the shared load balancer and manage TLS certificates. |
| EKS Pod Identity and IAM | Give workloads access to their own AWS resources. A permissions boundary limits the permissions service roles can receive. |
| Prometheus and Grafana | Collect metrics, evaluate alert rules and display service dashboards. EBS CSI provisions monitoring storage. |

## Build and release a service

### Publish the image

Service repositories call the [reusable build and push workflow](.github/workflows/build-and-push.yml). Pull requests build the container for validation. Eligible pushes to the service’s `main` branch publish the image to its ECR repository.

For `orders-api`, development and production share the repository `linkly-svc-orders-api`. The publisher uses the role `linkly-svc-orders-api-publish`. Application pods have separate permissions for runtime access.

The publishing job checks the ECR digest, signs newly published digests with Cosign using GitHub Actions OIDC and verifies the signature. Verification checks the expected workflow identity, issuer, caller repository and commit. A retry verifies an existing image without overwriting its immutable tag.

A signature ties the digest to the signing identity. It does not tell you which packages the image contains or whether a critical vulnerability blocks deployment. For those checks, look for a software bill of materials (SBOM) and the scan result for the same digest. ECR scan-on-push alone does not block deployment.

See the [build guide](docs/build-and-push.md) for caller inputs, permissions and retry behaviour, and the [shared workflow guide](docs/shared-workflows.md) for versioning.

### Container image security (CI-09)

- Trivy scans every built service image before ECR publication.
- CRITICAL findings block publishing and deployment.
- HIGH and lower findings are reported but do not block.
- Scanner failures and artifact integrity mismatches fail closed.
- Successful builds generate a CycloneDX SBOM.
- Published-image SBOMs are named using the registry digest.
- Vulnerability exceptions require a date, reason and peer review.

#### Local validation — 29 December 2026

| Measurement | Result |
|---|---|
| Go warm-cache scan | 0.730 seconds |
| Go critical findings | 0 - PASS |
| Debian critical findings | 17 - BLOCKED |
| Vulnerability database unavailable | BLOCKED |
| Go SBOM components | 3 |
| Debian SBOM OS packages | 84 |
| Automated regression tests | 45/45 passed |

#### GitHub Actions integration validation

| Test | Result |
|---|---|
| Go template vulnerability gate | PASS - zero CRITICAL findings |
| Outdated Debian image | BLOCKED - 17 CRITICAL findings |
| Go scan action and policy evaluation | Approximately 11 seconds |
| Complete Go test workflow | 49 seconds |
| CycloneDX SBOM artifact | Downloaded and inspected |
| Negative test report | Uploaded and downloaded |

- [Successful Go workflow](https://github.com/team-charlie-coderco1/golden-path-go-template/actions/runs/52624465127)
- [Expected vulnerability rejection](https://github.com/team-charlie-coderco1/golden-path-go-template/actions/runs/52624899316)

The observed scan duration meets the two-minute target.
Incremental build overhead, live ECR publication and
registry-digest SBOM retrieval remain to be verified.

See [container build and push documentation](docs/build-and-push.md).

### Verify development

The first deployment can serve a placeholder image. A successful HTTPS response proves the route works. To check that your code is running, compare the published digest with the image ID in the development pod.

For this example, open `services/orders-api/dev/values.yaml` in the GitOps repository and check the following.

- The service build published its own image and verified the digest.
- The development values reference the service’s ECR repository and the tested digest. The automated development update runs only when the caller supplies `dev-service` and publication succeeds.
- The health probes match the application’s endpoints. Argo CD reports the service as **Synced** and **Healthy**.
- For a web service, make a request over HTTPS and check request rate, error rate and latency in Grafana. For a worker, confirm that it processes a test message.

### Promote to production

Run [Promote Image](https://github.com/team-charlie-coderco1/golden-path/actions/workflows/promote-image.yml) from `main` with the service name and the exact SHA-256 digest tested in development. Review the resulting GitOps PR and confirm the production values reference the same image. After merge, check Argo CD health and the running image ID.

Promotion reuses the tested image. To roll back, restore the last known good digest through a reviewed GitOps change. The [promotion and rollback guide](docs/image-promotion.md) includes the verification commands.

## Operate the platform

Start with the [platform setup guide](docs/README.md) for prerequisites, AWS account checks, Terraform versions and initial provisioning. Engineers use AWS IAM Identity Center. Workflows use short-lived OIDC credentials. Keep credentials, state and saved plan files out of Git.

### Infrastructure changes

For platform and service changes, open a feature PR into `develop`, review the Terraform plan and promote `develop` to `main` through a separate PR. Use a merge commit for promotion so the next comparison retains the shared history. The service pipeline expects one service stack per change. Bootstrap, OIDC and the persistent ledger follow the separate procedures in the [setup guide](docs/README.md).

| Terraform directory | Scope |
|---|---|
| [bootstrap](terraform/bootstrap/README.md) | Remote state storage, bucket policies and budget |
| [oidc](terraform/oidc/README.md) | GitHub trust, deployment roles and permission boundaries |
| [persistent](terraform/persistent/) | DynamoDB request ledger retained between platform rebuilds |
| [platform](terraform/platform/README.md) | VPC, EKS, cluster add-ons and CodeBuild projects |
| [services](terraform/services/) | Shared image repositories and environment-specific AWS resources |
| [modules](terraform/modules/) | Reusable VPC, EKS, IAM, Pod Identity, ECR, S3 and SQS components |

Each deployed root needs its own remote state. For the example service, the shared stack uses `services/orders-api/shared/terraform.tfstate`. Environment-specific stacks use `dev` or `prod` in place of `shared`. Check that the root declares the S3 backend and that Terraform initialises the expected key. A missing backend warning needs investigation even if initialisation succeeds.

### Check a running cluster

After following the setup guide and confirming the intended AWS account and Kubernetes context, use these read-only checks.

```bash
kubectl config current-context
kubectl get nodes
kubectl get applications,applicationsets -n argocd
kubectl get ingress -A
kubectl get pods,pvc -n monitoring
kubectl get servicemonitors,prometheusrules -A
```

Grafana and Prometheus use separate gp3 volumes of 5 GiB and 10 GiB respectively. Dashboards and alert rules come from Git. Check that the service dashboard contains recent data and that its rules are visible under the Prometheus data source in Grafana.

### Tear down and verify

Follow the [teardown procedure](docs/teardown.md). The approved destroy workflow runs Kubernetes cleanup through CodeBuild while the cluster controllers are still available. It checks load balancers and monitoring volumes before applying the platform destruction plan.

Service stacks have independent state. Review their repositories, buckets, queues and roles separately. Agree what must be retained before emptying a repository or deleting data. The state bucket, OIDC foundation and request ledger survive normal platform teardown.

Run these checks from the repository root with the intended AWS profile and region selected.

```bash
bash scripts/verify-clean.sh
bash scripts/verify-clean.sh --only volumes
```

Record the results in the [teardown log](docs/teardown-log.md). The [verification guide](docs/verify-clean.md) explains the checks and their scope.

## Troubleshooting

| Symptom | First check |
|---|---|
| A service request stopped halfway through | Find the failed front-door step and the existing branches or PRs before retrying the same request. |
| Terraform reports a missing backend | Check the root’s S3 declaration and effective state key before applying. |
| The saved plan is stale | Inspect intervening changes and generate a fresh plan for review. |
| CodeBuild fails before logs appear | Inspect the build phase contexts for network or IAM errors. |
| The build passed but the service still shows the placeholder | Check the caller’s `dev-service` input, the GitOps PR and the running image digest. |
| Grafana shows no traffic | Send a request to the service and inspect the Traefik scrape target, service labels and dashboard time range. |

## Further reading

- [Pipeline triggers, approvals and failure handling](docs/pipelines.md)
- [Resource ownership and cost allocation](docs/TAGGING.md)
- [Automation scripts and local tests](scripts/README.md)
- [Linkly company background](linkly/company.md) and [engineering interviews](linkly/interviews.md)
- [CoderCo simulation brief](BRIEF.md) and [project milestones](START-HERE.md)
