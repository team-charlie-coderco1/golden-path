# Architecture Decisions

This document records the key architectural decisions made when designing Linkly's Internal Developer Platform (IDP): the reasoning, alternatives considered and trade-offs.

## 1. Shared EKS Cluster for Development and Production

**Decision:** One EKS cluster with separate `dev` and `prod` namespaces.

**Reasoning:** Lower cost than separate clusters, shared platform tooling, standardised deployments.

**Alternatives considered:** Separate clusters per environment.

**Trade-offs:** Namespaces give logical separation, not complete isolation — a cluster-level failure can affect both environments. RBAC, network policies and resource quotas strengthen the boundary.

## 2. GitHub as the Developer Front Door

**Decision:** Use a GitHub Actions workflow (`workflow_dispatch`) with repository templates for self-service service creation, instead of deploying Backstage.

**Reasoning:** Developers request a service by language (Go or Python), type (web service or worker), description and any AWS resource needed. The workflow generates a repository from the matching template — starter code, Dockerfile, CI workflow, Helm values — opens the GitOps pull request, and opens the Terraform pull requests for shared, dev and prod resources. Avoids the hosting, database and maintenance cost of a dedicated developer portal.

**Reliability:** Onboarding progress is tracked in a DynamoDB ledger, one entry per service, holding the run ID, a lease with an expiry, and which steps have completed. Conditional writes mean only one run can hold a valid lease at a time; if a run dies mid-flight, another can acquire the lease once it expires. A rerun checks what already exists before creating anything, since the lease alone can't guarantee a step runs exactly once. The ledger's own Terraform state is kept across platform teardown, so progress survives a rebuild.

**Authentication:** The `team-charlie-front-door` GitHub App authenticates with short-lived installation tokens, not a personal access token, scoped to Administration (write, to create repos), Contents (read) and Metadata (read) only — no pull request or contents-write permission.

**Alternatives considered:** Backstage developer portal; manually creating and configuring repositories.

**Trade-offs:** Less polished than a dedicated portal, and templates must stay flexible enough to cover different languages and service types.

## 3. Separate Terraform State per Layer

**Decision:** A separate Terraform state file for each part of the platform, stored in S3 with native S3 locking.

| State | Contents |
|---|---|
| Bootstrap | State bucket and AWS budget |
| OIDC | Pipeline roles and the service permissions boundary |
| Persistent | DynamoDB ledger |
| Platform | VPC, EKS and CodeBuild |
| Services | One state each for a service's shared, dev and prod resources |

**Reasoning:** Shared infrastructure isn't owned by either application environment, so destroying dev can't touch it by accident, and environments can be managed independently.

**Alternatives considered:** One state file for everything; development owning both shared and dev infrastructure.

**Trade-offs:** More state files to maintain, and dependencies between them need managing carefully.

## 4. Managed Node Groups

**Decision:** One EKS managed node group, three on-demand `t3.medium` nodes in private subnets across three Availability Zones.

**Reasoning:** AWS manages the node lifecycle; supports spreading nodes across AZs without the operational burden of self-managed nodes.

**Alternatives considered:** Self-managed EC2 nodes; EKS Fargate profiles.

**Trade-offs:** Less control over the node lifecycle than self-managed nodes; still needs capacity planning, upgrades and monitoring.

## 5. AWS Classic Load Balancer in Front of Traefik
 
**Decision:** One AWS Classic Load Balancer as the public entry point, forwarding to Traefik inside EKS, which handles routing and TLS.
 
**Reasoning:** A single public entry point instead of one load balancer per service. Kubernetes creates the CLB directly from the Traefik Service, with no extra controller to run; the CLB only forwards TCP. An AWS Network Load Balancer was the initial preference, but the AWS account did not allow creating one, which made the Classic Load Balancer the practical choice rather than purely a design preference.
 
**Alternatives considered:** AWS NLB (not available on this account); ALB with the AWS Load Balancer Controller (duplicates what Traefik already does); a load balancer per service.
 
**Trade-offs:** Clear separation between AWS-level and Kubernetes-level routing, but Traefik is an extra cluster component and an extra layer to troubleshoot.

## 6. Observability

**Decision:** `kube-prometheus-stack` (Prometheus, Grafana, Prometheus Operator, ServiceMonitor/PodMonitor, PrometheusRule), deployed and managed through Argo CD.

**Reasoning:** Consistent metrics collection across services, integrates naturally with Kubernetes, gives on-call visibility into application health. Grafana dashboards are provisioned automatically through labelled ConfigMaps from the shared Helm chart; alerts use PrometheusRule with configurable thresholds and are labelled by squad and service. Retention and resource limits are kept short/small since the stack is torn down between sessions.

**Metrics collected per HTTP service:** CPU, memory, available replicas, container restarts, request rate, error rate, latency. Application-level metrics need instrumentation in the application itself.

**Storage:** Encrypted gp3 EBS volumes (10 GiB Prometheus, 5 GiB Grafana) via the EBS CSI driver, with `Delete` reclaim policy so volumes are removed with their claims at teardown. Estimated cost at $0.0928/GB-month: ~$1.39/month while provisioned continuously; actual cost depends on how long the monitoring stack stays up.

**Alternatives considered:** AWS CloudWatch as the primary platform (less Kubernetes-native); AWS-managed Prometheus/Grafana (extra managed-service cost); a single Prometheus instance (simpler, single point of failure); `emptyDir` storage (cheaper, loses history on pod replacement); `Retain` reclaim policy (keeps data, risks ongoing charges and needs manual cleanup).

**Trade-offs:** Monitoring history is lost after a successful teardown; the setup gives no backups or high availability; the EBS CSI driver needs its own IAM permissions.

**Verification:** after a deploy, confirm the CSI add-on is active, both PVCs are Bound, the EBS volumes are encrypted gp3, and a service dashboard and at least one alert rule are visible in Grafana. After teardown, `scripts/verify-clean.sh --only volumes` confirms no EBS volumes remain.

## 7. Platform Secrets

**Decision:** OIDC and EKS Pod Identity for AWS access; everything else in SSM Parameter Store, GitHub Actions secrets, or Kubernetes Secrets — each secret held by the system that uses it.

**Reasoning:** Keeps sensitive values out of Git and container images; temporary credentials remove the need to store AWS keys at all.

**Alternatives considered:** AWS Secrets Manager with External Secrets Operator (extra cost and a controller for a small number of secrets); encrypted secrets committed to Git.

**Trade-offs:** Simple and low-cost, but each secret is rotated wherever it's held rather than centrally.

## 8. AWS Resource Requests via Reviewed Terraform PRs

**Decision:** Developers can request an S3 bucket on the new-service form. The front door opens reviewed Terraform pull requests for dev and prod.

**Provisioning workflow:** front door opens the PR → automated checks validate formatting, configuration and tags → Terraform plans → the plan is posted on the PR → an independent reviewer approves (enforced by branch protection) → promotion to `main` applies the saved plan → result reported to the developer.

**Alternatives considered:** Direct automated provisioning (faster, less reviewed); manual console provisioning (drift-prone, inconsistent, no audit trail).

**Trade-offs:** Review adds waiting time, but it's the trade-off accepted for accountability and reduced security risk. See [Applying the Reviewed Plan](#13-applying-the-reviewed-plan).

## 9. Access and Security

**Decision:** GitHub Actions authenticates to AWS via OIDC and temporary credentials, not long-lived keys. Every pipeline role carries the `linkly-service-permissions-boundary`, which caps the access it can ever have and which the pipeline cannot weaken or remove. Each service gets its own IAM role via EKS Pod Identity, scoped to only its own resources.

**Access flow:** Service Pod → Service Account → EKS Pod Identity → service IAM role → its own S3 bucket (or other authorised resource).

**Alternatives considered:** Long-lived AWS keys (exposure and rotation risk); a shared IAM role across services (larger blast radius); IRSA instead of Pod Identity (established, but needs its own OIDC provider and trust config).

**Trade-offs:** Per-service roles and a permissions boundary mean more IAM resources to manage, in exchange for least privilege and a reduced blast radius per compromised service.

## 10. Updating Development with New Images

**Decision:** The shared build-and-push workflow opens a GitOps pull request to update a service's dev image after every publish, for any service that sets `dev-service`. Production is updated separately through a reviewed promotion, never automatically.

**Reasoning:** Developers never hand-edit image digests; every change is reviewed and recorded in Git; services deploy by digest, so the image that was built is the image that runs, and a rollback is just a PR restoring the previous digest.

**Implementation note:** the job checks the published image's repository, tag and digest against what's already in the dev values file, and only opens a PR when one of them differs — it also accepts the template's placeholder image as a valid starting point, so a brand-new service (which starts on a public placeholder image because its own ECR repository doesn't exist until its Terraform PR is reviewed and applied) gets its first real image swapped in automatically rather than needing a manual first edit.

**Alternatives considered:** Argo CD Image Updater (its own access to ECR and Git); pushing image changes straight to `main` (removes the review).

**Trade-offs:** Review adds time between a build finishing and dev picking it up.

## 11. Container Image Signing

**Decision:** Keyless container image signing with Sigstore Cosign and GitHub Actions OIDC, inside the shared build-and-push workflow. The immutable digest is signed after publishing to ECR, and the signature is verified before the publish job completes.

**Reasoning:** An image digest identifies the content but not who built it; keyless signing verifies the signing identity without managing long-lived signing keys, using the OIDC and ECR infrastructure that already exists.

**Alternatives considered:** Digests alone (simple, no signing identity); Cosign with managed keys (explicit control, but key storage and rotation).

**Implementation note:** the verification step checks the signing identity against a fixed, anchored pattern matching this workflow file at either the `v1` tag or the `main` branch. Only those two references ever pass — a dotted release tag (`v1.2.2`, say) fails verification even if it points at the identical commit. Any reusable-workflow pin in a service or template must therefore use the plain `v1` tag, never a specific version tag.

**Trade-offs:** No long-lived signing keys to rotate, and a consistent process across services, at the cost of an extra verification dependency during publish, and a versioning scheme with less flexibility than it first appears to have.

## 12. Private Cluster Bootstrap with CodeBuild

**Decision:** AWS CodeBuild, running inside the VPC, installs Argo CD after the platform is created and removes Kubernetes resources before it's destroyed.

**Reasoning:** The EKS public endpoint only accepts approved addresses, and GitHub-hosted runners use changing addresses, so they can't reach it directly. CodeBuild runs in the private subnets and reaches the cluster over the private endpoint; it's billed by the minute, so nothing runs between deployments, and rebuilds/teardowns need no manual `kubectl`.

**Alternatives considered:** Opening the public endpoint to GitHub-hosted runners (exposes the API to the internet); self-hosted runners in the VPC (servers to patch and pay for); bootstrapping from an engineer's laptop (depends on one person, hard to repeat).

**Trade-offs:** Two extra CodeBuild projects and IAM roles to maintain; logs split between GitHub Actions and CloudWatch.

## 13. Applying the Reviewed Plan

**Decision:** The Terraform plan created on a pull request is saved and applied exactly as reviewed, after approval.

**Reasoning:** Reviewers approve the actual changes that will be made, not just the code. The apply job checks the plan's checksum, commit and approval — from someone other than the author — before running. Plans are encrypted, since the repository is public.

**Alternatives considered:** Planning again after merge (the result can differ from what was reviewed); applying from a laptop (bypasses review, leaves no record).

**Trade-offs:** A stale plan (state changed underneath it) must be re-created and re-reviewed; the workflow needs extra checks and an encryption key.

## 14. Service Resources Apply from Main Only

**Decision:** Service resources are planned on pull requests but created only once the change reaches `main`. Merging to `develop` creates nothing in AWS.

**Reasoning:** Service and platform resources follow the same reviewed path, and each service environment has its own state, so a change affects one service at a time. Removing a service means removing its module while keeping its backend, so the pipeline can destroy the resources — deleting the folder instead would leave them running in AWS with no code managing them.

**Alternatives considered:** Applying from `develop` (faster, but before final review); applying from the pull request itself (before merge).

**Trade-offs:** A promotion PR is needed before any resource exists.

## 15. Image Publishing Access

**Decision:** Each service has its own publishing role, which can only push to that service's own ECR repository, and which only accepts GitHub OIDC tokens from the `main` branch of the matching repository.

**Reasoning:** A service can't publish to or replace another service's images, and pull-request builds can't publish at all.

**Alternatives considered:** One shared publishing role (any service could push anywhere); stored AWS access keys (no expiry, need rotation).

**Trade-offs:** The repository ID in the trust policy has to be a wildcard, since it isn't known at plan time — organisation ID, repository name and branch are still checked.

## 16. Image Deletion Stays Manual

**Decision:** Terraform never force-deletes ECR repositories. A person empties a repository by hand before it can be removed.

**Reasoning:** A pipeline run can't accidentally delete released images or their signatures; earlier images stay available for rollback up to the lifecycle limit.

**Alternatives considered:** Turning on `force_delete` (simpler removal, but one apply could wipe every image).

**Trade-offs:** Removing a service needs one manual step.

## 17. Pipeline Permission Changes

**Decision:** Pipeline roles and the service permissions boundary are applied by an authorised engineer from a saved plan, reviewed by a second person — never through the automated pipeline.

**Reasoning:** The pipeline must never be able to change or remove the boundary that limits it; changes to access get a person's attention instead of running automatically.

**Alternatives considered:** Applying permission changes through the pipeline (it could then widen its own access).

**Trade-offs:** Permission changes wait for someone with the right access to be available.

## 18. Cost and Teardown

**Decision:** Development infrastructure is provisioned when needed and torn down when idle through a CI/CD Terraform destroy workflow, rather than running continuously or on a fixed schedule.

**What's destroyed vs kept:** the destroy workflow removes the platform state — the shared cluster and its dev/prod workloads. The state bucket, OIDC roles, ledger, hosted zone, ECR repositories and service resources are kept, so the platform rebuilds from code. The destroy workflow is started manually and approved by a second person.

**Original estimate:** a design-phase estimate (EC2, EBS, EKS control plane, NAT gateway, load balancer, S3, ECR, CloudWatch) against three weeks of development at 120 billable hours came to roughly $46/month against a $200 total budget; actual spend was tracked through Cost Explorer and stayed within budget over the project (see `README.md`'s Cost section for the figure as last measured).

**Alternatives considered:** Running infrastructure 24/7 (simplest, most expensive); limiting to weekday working hours (partial saving, still idle time).

**Trade-offs:** Actual cost depends on how often the destroy workflow runs and how long things are left up between sessions; storage charges continue if a volume is retained rather than deleted at teardown.

## 19. Stakeholder Requirements

| Stakeholder | How the architecture addresses their needs |
|---|---|
| Priya — Developer | Self-service without manual tickets or Kubernetes configuration. |
| Tom — Senior Developer | Python, Go, web services, workers and configurable templates. |
| Amara — Security | Reviewed AWS changes, least privilege, temporary credentials. |
| Dan — Finance | Resource restrictions, tagging, budget monitoring, teardown. |
| Jas — On-call Engineer | Standardised services, ownership info, monitoring. |
| Kemi — CTO | Fast, secure service creation without unnecessary portal complexity. |
