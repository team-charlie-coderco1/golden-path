Golden Path
===========

Linkly runs development and production workloads on a shared EKS cluster in London. This repository contains the Terraform infrastructure, GitHub Actions workflows and automation scripts used to manage the platform.

The [GitOps repository](https://github.com/team-charlie-coderco1/golden-path-gitops) contains the shared Helm chart, service configurations and platform applications deployed by Argo CD.

Documentation
-------------

| Guide | Purpose |
|---|---|
| [Architecture decisions](decisions.md) | Technical decisions, alternatives and trade-offs |
| [Pipelines](pipelines.md) | Workflow triggers, AWS permissions and troubleshooting |
| [Shared workflows](shared-workflows.md) | Reusable workflows and versioning |
| [Build and push](build-and-push.md) | Building container images and publishing to ECR |
| [Image promotion](image-promotion.md) | Promoting images from dev to prod and performing rollbacks |
| [Resource tagging](TAGGING.md) | Resource ownership and cost allocation |
| [Teardown](teardown.md) | Removing platform infrastructure |
| [Verification](verify-clean.md) | Checking for remaining AWS resources |
| [Teardown log](teardown-log.md) | Previous teardown results and evidence |

Prerequisites
-------------

| Requirement | Details |
|---|---|
| AWS region | eu-west-2 |
| AWS authentication | AWS IAM Identity Center (SSO) |
| AWS CLI | Version 2 |
| Terraform | 1.15.0 or newer |
| AWS provider | Refer to the committed provider lock file |
| GitHub CLI | Required for repository and workflow operations |
| kubectl | Required for cluster verification and troubleshooting |

AWS authentication
------------------

Engineers authenticate through AWS SSO using short-lived credentials.

```bash
export AWS_PROFILE=team-charlie
export AWS_REGION=eu-west-2

aws sso login --profile team-charlie

aws sts get-caller-identity
```

Confirm the AWS account is `673664038538` and the assumed role belongs to the Team Charlie engineer permission set before continuing.

GitHub Actions authenticates through OpenID Connect (OIDC). Long-lived AWS access keys are not required.

Repository structure
--------------------

| Directory | Purpose |
|---|---|
| `.github/workflows/` | GitHub Actions workflows |
| `.github/ISSUE_TEMPLATE/` | Developer service request forms |
| `terraform/bootstrap/` | Remote state storage, bucket policies and AWS budget |
| `terraform/oidc/` | GitHub Actions authentication and IAM permissions |
| `terraform/persistent/` | DynamoDB Front Door ledger |
| `terraform/platform/` | Networking, EKS, Pod Identity, EBS CSI and CodeBuild |
| `terraform/services/` | Environment-specific service infrastructure |
| `terraform/modules/` | Reusable Terraform modules |
| `scripts/` | Bootstrap, service onboarding, testing and verification scripts |
| `tests/` | Mocked dependencies used for automated testing |
| `docs/` | Platform documentation and operational runbooks |

Terraform and remote state
--------------------------

Terraform state is stored in the encrypted S3 bucket `golden-path-state-673664038538`.

Each Terraform root maintains a separate state file. State locking uses native S3 lock files.

| Terraform root | State key | Deployment method |
|---|---|---|
| [Bootstrap](../terraform/bootstrap/README.md) | `bootstrap/terraform.tfstate` | Reviewed plan through AWS SSO |
| [OIDC](../terraform/oidc/README.md) | `oidc/terraform.tfstate` | Reviewed plan through AWS SSO |
| [Persistent](../terraform/persistent/) | `persistent/terraform.tfstate` | Reviewed plan through AWS SSO |
| [Platform](../terraform/platform/README.md) | `platform/terraform.tfstate` | GitHub Actions |
| [Services](../terraform/services/) | `services/<name>/<env>/terraform.tfstate` | GitHub Actions |

The DynamoDB ledger records service provisioning progress and prevents concurrent requests from creating duplicate resources.

The bootstrap, OIDC and persistent roots survive platform teardown.

Initial setup
-------------

For a new AWS account, follow the [bootstrap instructions](../terraform/bootstrap/README.md) to create the remote state bucket and configure state storage.

Once the backend is available, configure the OIDC roles and persistent infrastructure using independently reviewed Terraform plans.

For an existing environment, initialise the relevant Terraform root from its directory.

```bash
terraform init -reconfigure
terraform state list
terraform fmt -check
terraform validate
```

Confirm that the expected resources appear in state before planning any changes.

If the remote state already exists, do not overwrite it with local state.

Changes to foundational infrastructure must be reviewed by a second engineer before applying the saved plan. If the state changes after review, generate a fresh plan and have it reviewed again.

Infrastructure deployment
-------------------------

Changes are submitted through pull requests into `develop` and promoted to `main` through a reviewed promotion pull request.

1. Open a pull request containing the infrastructure changes.
2. Terraform Validation checks formatting, configuration and required resource tags.
3. Terraform generates a plan and publishes a summary for review.
4. A second engineer reviews the proposed changes.
5. Promotion to `main` triggers the relevant deployment workflow.
6. Terraform Apply verifies and applies the approved saved plan.

The apply workflow checks the associated pull request, validation run, Terraform version, working directory and plan checksum before proceeding.

Platform and service infrastructure must be deployed through the pipeline.

GitHub Actions permissions
--------------------------

| IAM role | Responsibility |
|---|---|
| `team-charlie-terraform-plan` | Terraform planning and infrastructure discovery |
| `team-charlie-terraform-apply` | Applying approved infrastructure changes |
| `team-charlie-terraform-destroy-plan` | Generating the platform destruction plan |
| `team-charlie-terraform-destroy` | Executing approved platform destruction |
| `team-charlie-front-door` | Updating the service provisioning ledger |

The OIDC trust policies restrict access using the GitHub organisation, repository and permitted workflow context.

The trust configuration is maintained in [terraform/oidc](../terraform/oidc/).

Service workload roles use the `linkly-svc-` naming prefix and the `linkly-service-permissions-boundary` permissions boundary. Individual IAM policies restrict access to the resources belonging to that service.

Service onboarding
------------------

Developers can request a service through the New Service issue form or the Front Door workflow.

The workflow validates the request, acquires a lease in the DynamoDB ledger and checks which provisioning steps have already completed.

A GitOps pull request creates separate development and production configurations.

```text
services/
└── orders/
    ├── dev/
    │   └── values.yaml
    └── prod/
        └── values.yaml
```

When `CREATE_REPO=true`, the workflow can create a service repository from the configured template.

When `TERRAFORM_PRS=true` and an S3 bucket is requested, the workflow opens separate Terraform pull requests for development and production.

Service infrastructure follows this directory structure.

```text
terraform/services/
└── orders/
    ├── dev/
    └── prod/
```

Each service Terraform pull request must contain changes for a single service environment.

Interrupted requests can be rerun using the same service details. The runner checks existing resources and recorded progress before creating anything.

Kubernetes and Argo CD bootstrap
--------------------------------

Following a successful platform Terraform apply, GitHub Actions starts the `linkly-platform-bootstrap` CodeBuild project.

CodeBuild runs inside the private VPC subnets and connects to the private EKS API endpoint over HTTPS. This allows the public endpoint to remain restricted to authorised CIDRs.

The bootstrap process:

1. Configures kubectl access to `linkly-platform`.
2. Waits for Kubernetes worker nodes to become Ready.
3. Installs Argo CD using the pinned installation manifest.
4. Configures Kubernetes permissions for automated teardown.
5. Creates Grafana administrator credentials if required.
6. Retrieves the read-only GitOps deploy key from SSM Parameter Store.
7. Registers the GitOps repository with Argo CD.
8. Applies the root Application.
9. Checks platform application synchronisation and health.

Service-only Terraform deployments skip Kubernetes bootstrap.

The implementation is maintained in [bootstrap-argocd.sh](../scripts/bootstrap-argocd.sh).

**CodeBuild configuration**

| Setting | Value |
|---|---|
| Project | `linkly-platform-bootstrap` |
| Network | Private VPC subnets |
| EKS connectivity | Private endpoint over HTTPS |
| Authentication | Dedicated IAM role and EKS access entry |
| Kubernetes access | AmazonEKSClusterAdminPolicy |
| GitOps credentials | SSM SecureString |
| Build timeout | 35 minutes |
| Log retention | 7 days |
| Concurrent builds | 1 |

**IAM propagation**

IAM policy updates can take time to become effective.

If CodeBuild fails during the queued phase with `UNAUTHORIZED_OPERATION_DELETE_NETWORK_INTERFACE`, the workflow retries after 30 seconds and then 60 seconds.

A maximum of three attempts is permitted. Unrelated failures stop the workflow immediately.

Only the CodeBuild execution is retried.

**Grafana credentials**

The bootstrap script creates the `grafana-admin-credentials` Secret in the `monitoring` namespace before deploying the root Application.

Existing credentials are preserved during subsequent deployments.

If the Grafana persistent volume claim exists but its credentials are missing, bootstrap stops to prevent a mismatch with the existing Grafana database.

**Prerequisites**

- The required OIDC permissions must be deployed.
- Private subnets must have working DNS and outbound HTTPS connectivity.
- The GitOps deploy key must exist in SSM Parameter Store at `/golden-path/argocd/gitops-deploy-key`.
- The read-only deploy key must be registered with the GitOps repository.

**Verification**

```bash
aws eks update-kubeconfig --region eu-west-2 --name linkly-platform

kubectl config current-context
kubectl get nodes
kubectl get pods -n argocd
kubectl get applications -n argocd
kubectl get applicationsets -n argocd
kubectl get pods -n monitoring
kubectl get pvc -n monitoring
```

The platform applications should report `Synced` and `Healthy`. The `services` ApplicationSet should be present and both monitoring persistent volume claims should be Bound.

**Build logs**

The GitHub Actions workflow reports the CodeBuild execution ID.

```bash
aws logs tail /aws/codebuild/linkly-platform-bootstrap \
  --region eu-west-2 \
  --since 1h
```

If CodeBuild fails before the build container starts, inspect the build phases using `aws codebuild batch-get-builds`.

**Manual recovery**

If bootstrap fails after Terraform has successfully provisioned the platform, confirm the CodeBuild execution has stopped and identify the failed step.

1. Authenticate through AWS SSO and confirm the Kubernetes context.
2. If installation failed, apply the same Argo CD v3.6.7 installation manifest used by the bootstrap script.
3. Wait for the Argo CD controllers to become ready.
4. Verify the teardown permissions and Grafana credentials.
5. If repository registration failed, retrieve the existing deploy key and recreate the GitOps repository Secret using the bootstrap script as a reference.
6. From the GitOps repository, apply `bootstrap/root-app.yaml` if required.
7. Repeat the verification checks.

Complete only the remaining steps and record any manual intervention.

Do not install Argo CD through Helm over the existing manifest-based installation. The two installation methods can conflict.

Monitoring and storage
----------------------

Prometheus and Grafana are deployed through Argo CD using the kube-prometheus-stack Helm chart.

Terraform provisions the AWS EBS CSI managed add-on and its dedicated IAM role through EKS Pod Identity.

The GitOps repository manages the monitoring StorageClass and persistent volume claims.

| Component | Configuration |
|---|---|
| StorageClass | `monitoring-gp3` |
| Prometheus | 10 GiB |
| Grafana | 5 GiB |
| Volume type | Encrypted gp3 |
| Access mode | ReadWriteOnce |
| Reclaim policy | Delete |
| Prometheus retention | 2 days or 1 GB |

Service dashboards and alert rules are provisioned through the shared Helm chart.

See [Architecture decisions](decisions.md) for the storage decision, cost and trade-offs.

Teardown and verification
-------------------------

Platform teardown is performed through the Terraform Destroy workflow.

1. Agree a teardown window with the team.
2. Run the pre-destroy checks described in the [teardown runbook](teardown.md).
3. Start Terraform Destroy from `main`.
4. Select `platform` and enter `DESTROY` to confirm.
5. Have a second engineer review the destruction plan and approve execution through `destroy-platform`.

When the cluster exists, the `linkly-platform-teardown` CodeBuild project removes the Argo CD applications and monitoring persistent volume claims.

The workflow waits for Kubernetes-managed load balancers and monitoring volumes to be removed before proceeding with the approved Terraform destruction plan.

After teardown, run the following commands from the repository root.

```bash
bash scripts/verify-clean.sh

bash scripts/verify-clean.sh --only volumes
```

Record the results in the [teardown log](teardown-log.md).

If destruction fails partway through and Terraform state changes, generate a fresh destruction plan and obtain approval again before continuing.

**Resources retained after teardown**

| Resource | Reason |
|---|---|
| Terraform state bucket | Preserves remote state across rebuilds |
| AWS budget | Maintains cost monitoring |
| GitHub OIDC provider and IAM roles | Allows subsequent pipeline executions |
| DynamoDB ledger | Preserves service provisioning progress |
| Route 53 hosted zone | Maintains domain configuration |
| GitOps deploy key | Allows repository registration during rebuilds |
| Service infrastructure and ECR repositories | Managed separately from platform infrastructure |

Configuration and credentials
-----------------------------

| Configuration | Purpose |
|---|---|
| `PUBLIC_ACCESS_CIDRS` | Restricts public EKS API access |
| `TF_PLAN_ENCRYPTION_KEY` | Encrypts and decrypts Terraform plan artifacts |
| AWS SSO | Engineer access |
| GitHub OIDC | Pipeline authentication |
| SSM Parameter Store | GitOps deploy key |
| Kubernetes Secrets | In-cluster credentials |

All supported Terraform-managed resources must include `Team`, `Service`, `Environment` and `CostCentre` tags.

Never commit AWS credentials, private keys, authentication tokens, Terraform plans, state files or `.terraform/` directories.

Commit `.terraform.lock.hcl` files to maintain consistent provider versions.

Troubleshooting
---------------

| Symptom | Resolution |
|---|---|
| AWS SSO credentials expired | Run `aws sso login --profile team-charlie` |
| Terraform state appears empty | Verify the AWS account, backend bucket and state key |
| Saved Terraform plan is stale | Generate a new plan and obtain independent review |
| OIDC authentication failure | Check the repository identity, trust policy and workflow context |
| CodeBuild fails during queueing | Inspect the build phases and IAM authorisation details |
| EKS connection timeout | Check endpoint access, VPC connectivity, DNS and security groups |
| Kubernetes access denied | Verify the IAM role, EKS access entry and Kubernetes permissions |
| GitOps authentication failure | Verify the deploy key and repository URL |
| Grafana fails to start | Check the administrator Secret, persistent volume claim and pod events |
| Application OutOfSync or Degraded | Inspect the Application conditions and Kubernetes events |
| Resources remain after teardown | Review the destruction logs and run the verification script |

Documentation verification
--------------------------

- [ ] A second engineer has followed this guide from a clean start.
- [ ] The documented steps have been independently verified against the implementation.
- [ ] Changes have been reviewed and merged.
