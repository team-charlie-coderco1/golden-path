Platform infrastructure
=======================

This directory contains the Terraform configuration for the shared Linkly platform in AWS.

Infrastructure changes are reviewed through pull requests and deployed through GitHub Actions. The platform can be rebuilt and destroyed through the deployment workflows.

Infrastructure
--------------

| Component | Purpose |
|---|---|
| VPC | Public and private networking across three availability zones |
| NAT gateway | Outbound internet access for private workloads |
| EKS | Managed Kubernetes control plane |
| Managed node group | Worker nodes for platform and service workloads |
| IAM roles | AWS permissions for infrastructure and platform components |
| EKS Pod Identity | AWS access for Kubernetes service accounts |
| EBS CSI driver | Persistent storage for Prometheus and Grafana |
| CodeBuild bootstrap | Kubernetes and Argo CD installation |
| CodeBuild teardown | Kubernetes resource removal before infrastructure destruction |
| CloudWatch | Bootstrap and teardown logs |

Configuration
-------------

| Setting | Value |
|---|---|
| AWS account | `673664038538` |
| Region | `eu-west-2` |
| Cluster name | `linkly-platform` |
| Kubernetes version | `1.37` |
| VPC CIDR | `10.0.0.0/16` |
| Availability zones | `eu-west-2a`, `eu-west-2b`, `eu-west-2c` |
| Instance type | `t3.medium` |
| Capacity type | `ON_DEMAND` |
| Minimum nodes | 1 |
| Desired nodes | 2 |
| Maximum nodes | 3 |

The shared configuration is defined in [terraform.tfvars](terraform.tfvars).

Files
-----

| File | Purpose |
|---|---|
| [main.tf](main.tf) | Networking, EKS, IAM and Pod Identity |
| [provider.tf](provider.tf) | AWS provider and remote state |
| [variables.tf](variables.tf) | Input variables and validation |
| [terraform.tfvars](terraform.tfvars) | Platform configuration |
| [outputs.tf](outputs.tf) | Cluster and networking outputs |
| [ebs-csi.tf](ebs-csi.tf) | EBS CSI managed add-on and controller permissions |
| [codebuild.tf](codebuild.tf) | Bootstrap and teardown projects, networking and permissions |

Requirements
------------

- Terraform 1.15.0 or later
- AWS provider compatible with `~> 6.75.0`
- AWS CLI and an authorised AWS SSO session
- kubectl for cluster verification
- Existing Terraform state bucket and GitHub OIDC roles

Remote state
------------

Terraform state is stored in S3 with encryption and native S3 state locking enabled.

| Setting | Value |
|---|---|
| Bucket | `golden-path-state-673664038538` |
| Key | `platform/terraform.tfstate` |
| Region | `eu-west-2` |

The state bucket is managed separately by the [bootstrap configuration](../bootstrap/README.md) and survives platform teardown.

Each Terraform root has its own state.

Resource tagging
----------------

The AWS provider applies the following default tags.

| Tag | Value |
|---|---|
| Team | platform |
| Service | platform |
| Environment | shared |
| CostCentre | engineering |

Keep these values consistent across the Terraform roots. See [TAGGING.md](../../docs/TAGGING.md) for the tagging requirements.

Cluster access
--------------

The EKS API has public and private access enabled.

Public access is restricted to approved IP addresses. GitHub Actions receives the authorised CIDR list through the `PUBLIC_ACCESS_CIDRS` repository secret.

For local planning, supply the complete approved list in `terraform/platform/local.auto.tfvars`.

```hcl
public_access_cidrs = ["<approved-public-ip>/32"]
```

This file is excluded from Git. Personal IP addresses must remain outside the repository.

Cluster administrators are configured through `admin_principal_arns`. Use the full IAM role ARN, including the AWS Identity Centre role path where applicable.

To connect to a running cluster:

```bash
export AWS_PROFILE=team-charlie
export AWS_REGION=eu-west-2

aws sso login --profile team-charlie

aws sts get-caller-identity

aws eks update-kubeconfig \
  --region eu-west-2 \
  --name linkly-platform

kubectl get nodes
kubectl get namespaces
```

Your public IP must be authorised and your IAM principal must have the appropriate EKS access entry.

Deployment
----------

1. Create a feature branch from `develop`.
2. Open a pull request into `develop`.
3. Review the Terraform plan and validation results.
4. Obtain approval and merge.
5. Promote `develop` to `main` through a reviewed pull request.
6. Terraform Apply uses the approved saved plan.
7. CodeBuild bootstraps Kubernetes and Argo CD inside the VPC.

The deployment process is documented in [pipelines.md](../../docs/pipelines.md).

Kubernetes bootstrap
--------------------

GitHub-hosted runners use changing public IP addresses, which makes direct access to the restricted EKS API unsuitable for automated deployment.

The `linkly-platform-bootstrap` CodeBuild project runs inside the private subnets and connects to the EKS API over HTTPS.

The project runs [bootstrap-argocd.sh](../../scripts/bootstrap-argocd.sh) to:

- Configure Kubernetes access.
- Install Argo CD.
- Configure Kubernetes permissions for teardown.
- Prepare Grafana administrator credentials.
- Retrieve the GitOps deploy key from Systems Manager Parameter Store.
- Register the GitOps repository.
- Create the root Argo CD Application.
- Verify platform application synchronisation and health.

The apply workflow allows up to three attempts for the specific CodeBuild network interface authorisation failure caused by IAM propagation delays. Retries are separated by 30 and 60 seconds.

Other build failures require investigation.

Argo CD manages the platform applications and service deployments from the [GitOps repository](https://github.com/team-charlie-coderco1/golden-path-gitops).

To check deployment progress:

```bash
kubectl get applications -n argocd

kubectl get applicationsets -n argocd

kubectl get pods -A

aws logs tail /aws/codebuild/linkly-platform-bootstrap \
  --since 15m \
  --follow
```

Monitoring storage
------------------

The EBS CSI driver is installed as an EKS managed add-on with a dedicated controller IAM role using Pod Identity.

The GitOps repository manages the encrypted `monitoring-gp3` StorageClass and persistent volume claims.

| Component | Storage |
|---|---|
| Prometheus | 10 GiB gp3 |
| Grafana | 5 GiB gp3 |

The StorageClass uses the `Delete` reclaim policy.

To inspect storage provisioning:

```bash
kubectl get storageclass

kubectl get pvc -n monitoring

kubectl get pv
```

The storage decision, costs and trade-offs are documented in [decisions.md](../../docs/decisions.md).

Local validation
----------------

Run these commands from the repository root to validate the configuration without connecting to the remote backend.

```bash
terraform -chdir=terraform/platform fmt -check

terraform -chdir=terraform/platform init \
  -backend=false \
  -input=false \
  -lockfile=readonly

terraform -chdir=terraform/platform validate
```

Platform applies and destroys are handled through the reviewed workflows.

Outputs
-------

| Output | Description |
|---|---|
| `cluster_name` | EKS cluster name |
| `cluster_endpoint` | Kubernetes API endpoint |
| `cluster_arn` | EKS cluster ARN |
| `vpc_id` | Platform VPC ID |
| `public_subnet_ids` | Public subnet IDs |
| `private_subnet_ids` | Private subnet IDs |

Teardown
--------

Terraform Destroy is triggered manually from `main` and requires independent approval through the `destroy-platform` environment.

The `linkly-platform-teardown` CodeBuild project removes Kubernetes resources before Terraform destroys the underlying infrastructure.

This allows Kubernetes controllers to release load balancers and persistent volumes while the cluster is still available.

To monitor Kubernetes teardown:

```bash
aws logs tail /aws/codebuild/linkly-platform-teardown \
  --since 15m \
  --follow
```

Once destruction has completed, run the verification script from the repository root.

```bash
bash scripts/verify-clean.sh
```

The Terraform state bucket, OIDC infrastructure and other deliberately persistent resources are managed separately.

Related documentation
---------------------

- [Platform setup](../../docs/README.md)
- [GitHub OIDC authentication](../oidc/README.md)
- [Deployment pipelines](../../docs/pipelines.md)
- [Infrastructure decisions](../../docs/decisions.md)
- [Teardown procedure](../../docs/teardown.md)
- [Cleanup verification](../../docs/verify-clean.md)
