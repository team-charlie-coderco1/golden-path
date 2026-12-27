# golden-path

The platform repo for Linkly's internal developer platform. It holds the Terraform that builds the AWS foundation and the Kubernetes cluster, plus the decisions and runbooks behind it.

> **Status: draft.** Sections marked **[NOT BUILT YET]** describe things that are planned but do not exist. Do not follow those sections yet. Remove this banner once a second engineer has followed the whole README and confirmed it matches the implementation (ticket CI-07).

## Developer guides

| Guide | Purpose |
|---|---|
| [Pipelines](pipelines.md) | Understand workflow triggers, AWS roles, environments and troubleshoot failed runs. |
| [Shared workflows](shared-workflows.md) | Use versioned GitHub Actions workflows and understand the release policy. |
| [Build and push](build-and-push.md) | Build container images and publish them to Amazon ECR. |
| [Image promotion](image-promotion.md) | Promote a tested image from dev to prod, verify deployment and perform a rollback. |

## Contents

1. [Architecture and decisions](#1-architecture-and-decisions)
2. [Prerequisites](#2-prerequisites)
3. [Authenticate to AWS](#3-authenticate-to-aws)
4. [Repo layout and who applies what](#4-repo-layout-and-who-applies-what)
5. [One-time bootstrap and remote state](#5-one-time-bootstrap-and-remote-state)
6. [Day-to-day: validate, plan, apply](#6-day-to-day-validate-plan-apply)
7. [Teardown and verification](#7-teardown-and-verification-not-built-yet)
8. [What is kept on purpose](#8-what-is-kept-on-purpose)
9. [Configuration and credentials](#9-configuration-and-credentials)
10. [Troubleshooting](#10-troubleshooting)

## 1. Architecture and decisions

- Architecture diagrams: `docs/architecture.md` *(add links when the diagrams are committed)*
- Architecture decision records (ADRs): `docs/adr/`
- Runbooks: `docs/` *(add links as runbooks are written)*

## 2. Prerequisites

| Need | Version / detail |
|---|---|
| AWS account | The team account, region `eu-west-2` |
| AWS SSO profile | Named `team-charlie` in `~/.aws/config` |
| AWS CLI | v2 |
| Terraform | 1.10 or newer (needed for S3-native state locking) |
| AWS provider | `~> 6.0`, the same in every Terraform folder |
| GitHub CLI (`gh`) | Optional, logged in with `gh auth login` |

## 3. Authenticate to AWS

Humans use short-lived SSO credentials. There are no long-lived access keys anywhere.

```bash
aws sso login --profile team-charlie
export AWS_PROFILE=team-charlie
aws sts get-caller-identity
```

The last command must show an assumed role starting with `AWSReservedSSO_TeamCharlie-Engineer-Permission_`. If it doesn't, stop and check your profile.

If the browser does not open on its own, copy the printed URL into a browser by hand.

## 4. Repo layout and who applies what

```
terraform/
├── bootstrap/   # state bucket and its safety rules
├── oidc/        # GitHub OIDC provider and pipeline roles
├── platform/    # VPC and EKS (modules below)            [NOT BUILT YET]
├── services/    # per-service AWS resources, one folder each [NOT BUILT YET]
└── modules/     # vpc/, eks/ and other reusable modules
```

| Folder | State key | Applied by |
|---|---|---|
| `bootstrap` | `bootstrap/terraform.tfstate` | A person, from a laptop, with SSO |
| `oidc` | `oidc/terraform.tfstate` | A person, from a laptop, with SSO |
| `platform` | `platform/terraform.tfstate` | The pipeline, after a reviewed PR |
| `services/<name>` | `services/<name>/<env>/terraform.tfstate` | The pipeline, after a reviewed PR |

`bootstrap` and `oidc` are applied by a person on purpose. They create the pipeline's own permissions, so the pipeline must not be able to change them. The state bucket policy enforces this.

A **root** is a folder you run Terraform in. A **module** (under `modules/`) is a reusable recipe that a root calls. Modules have no state of their own.

## 5. One-time bootstrap and remote state

There is **one** S3 bucket for all state: `golden-path-state-<ACCOUNT_ID>`. Separate state files (keys) keep the roots and services apart. Locking uses S3's own lock files (`.tflock`), so there is no DynamoDB table.

### First time ever (empty account)

1. `cd terraform/bootstrap`
2. Leave the `backend "s3"` block commented out.
3. `terraform init`, `terraform plan`, then read the plan.
4. `terraform apply`.
5. Check access: `aws s3 ls s3://golden-path-state-<ACCOUNT_ID>`
6. Uncomment the `backend "s3"` block.
7. `terraform init -migrate-state` and answer `yes`.
8. Confirm the state is in S3, then delete the local `terraform.tfstate*` files.

### The bucket already exists

If apply fails with `BucketAlreadyOwnedByYou`, Terraform does not know about a bucket that exists. Check what is in it first:

```bash
aws s3 ls s3://golden-path-state-<ACCOUNT_ID> --recursive
```

If state files are already there, use them. Uncomment the backend block and run `terraform init -reconfigure`. When it asks whether to copy local state to the new backend, answer **`no`** (this keeps the existing S3 state). Then run `terraform state list` and confirm your resources appear before planning.

### Then apply `oidc`

1. `cd terraform/oidc`
2. `terraform init -reconfigure` (answer `no` if asked about copying state)
3. `terraform plan`, read it, then `terraform apply`

Always back up state before risky changes:

```bash
aws s3 cp s3://golden-path-state-<ACCOUNT_ID>/bootstrap/terraform.tfstate ~/bootstrap-state-backup.json
```

## 6. Day-to-day: validate, plan, apply

### Humans, for `bootstrap` and `oidc`

```bash
terraform fmt -check
terraform validate
terraform plan
terraform apply
```

Read every plan. Do not apply if it shows an unexpected `destroy` or `replace`.

### The pipeline, for `platform` and `services` **[NOT BUILT YET]**

1. Open a pull request.
2. A plan runs with the read-only plan role and posts the result as a PR comment.
3. A second person reviews and approves. The author cannot approve their own PR.
4. Merging to `main` runs the apply with the apply role.

Both roles log in through GitHub OIDC. The role trust policies accept only this repo:

- Plan role: `repo:yassinsuleiman/golden-path:pull_request`
- Apply role: `repo:yassinsuleiman/golden-path:ref:refs/heads/main`

### Automated Kubernetes and Argo CD bootstrap

Following a successful platform Terraform apply, GitHub Actions starts
the `linkly-platform-bootstrap` AWS CodeBuild project.

CodeBuild runs inside the existing private VPC subnets and connects to
the private EKS API endpoint. This preserves the authorised public
access CIDRs without requiring a self-hosted GitHub runner.

#### Deployment flow

1. GitHub Actions applies the approved Terraform plan.
2. GitHub Actions starts the CodeBuild project.
3. CodeBuild configures kubectl using its dedicated IAM role.
4. Kubernetes worker nodes are checked for readiness.
5. Argo CD is installed using a pinned version.
6. The GitOps deploy key is retrieved securely from SSM Parameter Store.
7. The GitOps repository is registered with Argo CD.
8. The root Application is applied.
9. Platform applications are checked for synchronisation and health.
10. GitHub Actions reports the CodeBuild result.

Service-only Terraform deployments skip the bootstrap process.

The bootstrap implementation is maintained in
[scripts/bootstrap-argocd.sh](../scripts/bootstrap-argocd.sh).

#### Infrastructure and security

| Component | Configuration |
|---|---|
| CodeBuild project | linkly-platform-bootstrap |
| Network | Existing private VPC subnets |
| EKS connectivity | Private endpoint over HTTPS |
| Authentication | Dedicated IAM role and EKS access entry |
| Kubernetes permissions | AmazonEKSClusterAdminPolicy |
| GitOps credentials | SSM SecureString |
| Build timeout | 35 minutes |
| Log retention | 7 days |
| Concurrent builds | 1 |

#### Prerequisites

- Apply the independently reviewed OIDC permissions before platform deployment.
- Private subnets require working DNS and outbound HTTPS connectivity.
- The GitOps deploy key must exist in SSM Parameter Store.
- The read-only deploy key must be registered with the GitOps repository.

#### Build logs

The GitHub Actions workflow reports the CodeBuild build ID.

Detailed execution logs are available in CloudWatch under
`/aws/codebuild/linkly-platform-bootstrap`.

    aws logs tail /aws/codebuild/linkly-platform-bootstrap --region eu-west-2 --since 1h

#### Verification

```bash
aws eks update-kubeconfig --region eu-west-2 --name linkly-platform

kubectl get nodes
kubectl get pods -n argocd
kubectl get applications -n argocd
kubectl get applicationsets -n argocd
```

The platform applications should report `Synced` and `Healthy`. The `services` ApplicationSet should be present.

#### Manual fallback

If automatic bootstrapping fails after Terraform has successfully provisioned the platform, identify the failed step in the CodeBuild logs, confirm the build has stopped and continue manually from that point.

1. Authenticate to AWS and configure kubectl access to the cluster.
2. If installation failed, apply the same Argo CD v3.6.7 installation manifest used by the workflow.
3. Wait for the Argo CD deployments and application controller to become ready.
4. If repository registration failed, retrieve the existing read-only deploy key from SSM and create the GitOps repository Secret using the commands in the bootstrap script.
5. From the GitOps repository, apply the root Application using `kubectl apply -n argocd -f bootstrap/root-app.yaml`.
6. Run the verification commands above and confirm the applications are Synced and Healthy.

Only complete the remaining steps. Record any manual intervention in the deployment log.

**Do not install Argo CD using Helm on top of the manifest-based installation.** The two installation methods can conflict and attempt to manage the same Kubernetes resources.

#### Troubleshooting

| Symptom | Resolution |
|---|---|
| EKS connection timeout | Check CodeBuild subnet connectivity, VPC DNS and security group rules. |
| Kubernetes access denied | Verify the CodeBuild IAM role and EKS access entry. |
| SSM AccessDenied | Verify the deploy key parameter and CodeBuild role permissions. |
| GitOps authentication failure | Verify the read-only SSH deploy key and repository URL. |
| Application OutOfSync or Degraded | Inspect the affected Application and its Kubernetes events. |

## 7. Teardown and verification **[NOT BUILT YET]**

> To be written once the teardown script exists. It must cover:
>
> - How to run it (`scripts/teardown.sh`), and that it only touches the `platform` state.
> - The order: delete Argo CD apps and the Traefik load balancer first, then destroy the platform root.
> - The verification step (`scripts/verify-clean.sh`): no NAT gateways, load balancers, EBS volumes, Elastic IPs, network interfaces or tagged resources left.
> - How to read the result and what a pass looks like.

Never run `terraform destroy` in `bootstrap`. The state bucket has `prevent_destroy` on purpose.

## 8. What is kept on purpose

These survive teardown because everything else depends on them, and they cost very little.

| Kept | Why |
|---|---|
| State bucket (`bootstrap`) | Holds all Terraform state. Losing it is the one unrecoverable mistake. |
| GitHub OIDC provider and roles (`oidc`) | Pipelines cannot log in without them. |
| *(planned)* Route53 zone, ECR repos, budgets, CloudTrail | Persistent platform pieces. Add to this table when built. |

Everything in the `platform` root (VPC, NAT gateway, EKS) is destroyed at the end of each work session.

### Decommissioning the whole project

The bucket policy denies deleting state files, and the bucket has `prevent_destroy`. To remove the bucket at the very end, remove the `DenyStateDeletion` statement and the `prevent_destroy` setting, apply that change, then empty and delete the bucket. Otherwise it keeps billing.

## 9. Configuration and credentials

| What | Where it comes from |
|---|---|
| Human AWS access | SSO login (`aws sso login --profile team-charlie`), short-lived |
| Pipeline AWS access | GitHub OIDC, a short-lived role per run, no stored keys |
| AWS account ID and region | Terraform provider settings (`allowed_account_ids`, `eu-west-2`) |
| Tags | Terraform provider `default_tags`: `Project`, `Team`, `Service`, `Environment`, `CostCentre`, `ManagedBy` |

**Never commit** access keys, tokens, `*.tfstate` files, or the `.terraform/` folder. Commit `.terraform.lock.hcl`.

## 10. Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `No valid credential sources found` or `InvalidGrantException` | SSO login expired. Run `aws sso login --profile team-charlie`. |
| `aws sso login --profile` says it expects an argument | Check the profile name has no leading dash. |
| `BucketAlreadyOwnedByYou` (409) on apply | The bucket exists but is not in your state. See section 5, "The bucket already exists". |
| `terraform state list` shows only the data source | The backend block is still commented out, so Terraform is using empty local state. Uncomment it and run `init -reconfigure`. |
| Prompt: "Do you want to overwrite the state in the new backend?" | Answer **`no`** to keep the existing S3 state. |
| Provider version mismatch with the lock file | Run `terraform init -upgrade`, then commit the new lock file. |
| `AccessDenied` on the state bucket | The role is not in the bucket policy's allowed list. Add new roles to `authorised_roles` in `bootstrap`. |
| `Not authorized to perform sts:AssumeRoleWithWebIdentity` | The role's `sub` condition does not match what GitHub sends. Print the real value with a temporary workflow and compare. |

## Sign-off (CI-07)

- [ ] Another engineer followed this README from a clean start
- [ ] They confirmed each step matches the implementation
- [ ] Section 7 filled in and the **[NOT BUILT YET]** markers removed
- [ ] Links in section 1 added
- [ ] Changes merged through a reviewed PR