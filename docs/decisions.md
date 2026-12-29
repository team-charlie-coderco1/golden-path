# Architecture Decisions

This document records the key architectural decisions made when designing Linkly's Internal Developer Platform (IDP), including the reasoning, alternatives considered and trade-offs.

## 1. Shared EKS Cluster for Development and Production

**Decision:** Use one EKS cluster with separate `dev` and `prod` namespaces.

**Reasoning:**
- Reduces infrastructure costs compared with running separate clusters.
- Allows both environments to use the same platform tooling.
- Makes it easier to standardise deployments across squads.

**Alternatives considered:**
- Separate EKS clusters for development and production.
- Separate clusters for each engineering squad.

**Trade-offs:**
- Lower cost and less operational overhead.
- Namespaces provide logical separation, not complete isolation.
- A cluster-level failure can affect both environments.
- RBAC, network policies and resource quotas are needed to strengthen separation.

## 2. GitHub as the Developer Front Door

**Decision:** Use GitHub repository templates and GitHub Actions to provide self-service service creation instead of deploying Backstage.

**Reasoning:**
- Developers can create new services from standardised templates.
- Templates provide the initial repository structure, Dockerfile, CI workflow, Helm values and documentation.
- GitHub Actions automates repository setup.
- Avoids the hosting, database and maintenance costs of a dedicated developer portal.

**Alternatives considered:**
- Backstage developer portal.
- Manually creating repositories and configuring services.

**Trade-offs:**
- Lower cost and simpler to operate.
- Less polished than a dedicated developer portal.
- Does not provide Backstage's full service catalogue and plugin ecosystem.
- Templates must remain flexible enough to support different service types and languages.

## 3. Separate Platform, Development and Production Terraform State

**Decision:** Use separate Terraform state files for shared platform infrastructure, development and production.

**Reasoning:**
- Shared infrastructure should not be owned by either application environment.
- Prevents destroying development infrastructure from accidentally affecting shared platform components.
- Allows environments to be managed independently.
- Makes infrastructure ownership clearer.

**Alternatives considered:**
- One state file for the entire infrastructure.
- Development owning both shared and development infrastructure.

**Trade-offs:**
- Better separation and reduced risk of accidental changes.
- More Terraform configurations and state files to maintain.
- Dependencies between states must be managed carefully.

## 4. Managed Node Groups

**Decision:** Use EKS managed node groups for Kubernetes worker nodes.

**Reasoning:**
- AWS manages the underlying EC2 instance lifecycle and node group integration.
- Reduces the operational burden of managing worker nodes manually.
- Supports distributing worker nodes across the three Availability Zones.

**Alternatives considered:**
- Self-managed EC2 worker nodes.
- EKS Fargate profiles.

**Trade-offs:**
- Simpler node management and integration with EKS.
- Less control over the underlying node lifecycle than self-managed nodes.
- Worker nodes still require capacity planning, upgrades and monitoring.

## 5. AWS Network Load Balancer in Front of Traefik

**Decision:** Use an AWS Network Load Balancer as the external entry point, forwarding traffic to Traefik inside EKS.

**Reasoning:**
- Provides a single public entry point for application traffic.
- Traefik handles routing to individual Kubernetes services.
- Avoids provisioning a separate public load balancer for every application.
- Keeps external traffic handling separate from Kubernetes ingress routing.

**Alternatives considered:**
- AWS Application Load Balancer with AWS Load Balancer Controller.
- Separate load balancers for individual services.

**Trade-offs:**
- Clear separation between AWS-level traffic distribution and Kubernetes routing.
- Requires maintaining Traefik as an additional cluster component.
- Introduces another layer to troubleshoot.

## 6. Prometheus for Metrics Collection

**Decision:** Use Prometheus alongside Grafana for application and infrastructure metrics.

**Reasoning:**
- Provides a consistent metrics collection approach across services.
- Integrates naturally with Kubernetes.
- Supports service-level dashboards and alerting.
- Gives on-call engineers visibility into application health and performance.

**Alternatives considered:**
- AWS CloudWatch as the primary metrics platform.
- Separate monitoring solutions for each squad.

**Trade-offs:**
- Flexible and integrates well with Kubernetes.
- Requires maintaining Prometheus, storage and retention settings.
- Metrics storage and resource consumption can increase costs.

## 7. AWS Secrets Manager for Application Secrets

**Decision:** Use AWS Secrets Manager to store application secrets and make them available to workloads through External Secrets Operator.

**Reasoning:**
- Keeps sensitive values out of Git repositories and container images.
- Provides centralised secret storage.
- Supports per-service access through individual IAM permissions.
- Allows Kubernetes secrets to be synchronised from AWS.

**Alternatives considered:**
- Storing secrets directly in Kubernetes Secrets.
- Using encrypted secrets committed to Git.

**Trade-offs:**
- Centralised management and access control.
- Additional AWS service costs and configuration.
- Secret rotation and synchronisation need to be managed.

## 8. Amazon SQS for Asynchronous Processing

**Decision:** Use Amazon Simple Queue Service (SQS) to decouple background processing from application services.

**Reasoning:**
- The `click-worker` service needs to consume queued click events.
- SQS allows services to send messages without waiting for background processing to finish.
- Decouples message producers from consumers.
- Automatically manages the underlying queue infrastructure.
- Supports independent scaling of background workers.

**Alternatives considered:**
- Redis as a message broker.
- RabbitMQ running inside EKS.
- Synchronous processing directly within the application.

**Trade-offs:**
- Managed service reduces infrastructure maintenance.
- Messages can be processed asynchronously, improving resilience during traffic spikes.
- SQS introduces additional AWS costs, although it is usage-based.
- Consumers must handle retries, duplicate message delivery and failed messages.
- A dead-letter queue (DLQ) should capture messages that repeatedly fail processing.

### GitHub App authentication and repository creation

The Front Door uses the `team-charlie-front-door` GitHub App
to authenticate using short-lived installation tokens instead
of personal access tokens.

The repository creation test requests the following permissions:

| Permission | Access | Purpose |
|---|---|---|
| Administration | Write | Create repositories from the Go template. |
| Contents | Read | Read and verify template files. |
| Metadata | Read | Retrieve repository information. |

Pull request permissions and contents write access are not
requested by the test workflow.

#### Verification

The `test-github-app.yml` workflow is manually triggered
from `main`.

The first run must create a private repository named
`live-11-app-test` from `golden-path-go-template` and verify
that README.md and .gitignore exist.

The second run must return the same repository ID without
creating another repository.

#### Organisation setup

The GitHub App is installed within the team-charlie-coderco1
organisation. A migration from a personal account is therefore
not required.

**Status:** Implementation complete. Live authentication,
repository creation, idempotency and minimum permissions
remain pending verification.

 ## 9. Background Workers & AWS Access

Background workers run as Kubernetes Deployments and consume messages directly from their designated SQS queues.

#### Proposed Approach

- Dedicated Kubernetes ServiceAccounts for each workload.
- Per-service IAM roles through EKS Pod Identity.
- Environment-specific SQS queues and permissions.
- No public ingress for background workers.
- Fixed worker replica counts initially.
- Queue depth and message age monitored through CloudWatch metrics.

```text
Worker Pod
    |
    v
Kubernetes ServiceAccount
    |
    v
EKS Pod Identity
    |
    v
Service-specific IAM Role
    |
    v
Amazon SQS
```

#### Reasoning

EKS Pod Identity provides workload-specific AWS authentication without requiring long-lived AWS credentials.

Dedicated IAM roles allow permissions to be restricted to the AWS resources required by each service.

Background workers do not require public ingress because they initiate communication with SQS directly.

#### Alternatives & Trade-offs

- IRSA provides workload-specific AWS authentication but requires additional OIDC provider and IAM trust configuration.
- Per-service IAM roles improve permission isolation but increase the number of IAM resources to manage.
- Pod Identity requires the EKS Pod Identity Agent and compatible AWS SDKs.
- KEDA provides queue-based autoscaling but introduces an additional controller.
- Fixed replicas reduce initial complexity but may struggle with sudden increases in queue demand.

IAM role creation and Pod Identity associations should be automated through the resource provisioning process.

## 10. Observability & Alerting

The platform uses `kube-prometheus-stack`, deployed and managed through Argo CD.

#### Monitoring Components

| Component | Responsibility |
|---|---|
| Prometheus | Metrics collection and alert evaluation |
| Grafana | Application and infrastructure dashboards |
| Alertmanager | Alert grouping and routing |
| Prometheus Operator | Management of Prometheus monitoring resources |
| ServiceMonitor | Discovery of service metrics endpoints |
| PodMonitor | Discovery of Pod metrics endpoints |
| PrometheusRule | Alerting and recording rules |
| CloudWatch Exporter | Collection of AWS service metrics |

#### Proposed Approach

- Deploy `kube-prometheus-stack` through Argo CD.
- Use ServiceMonitor for HTTP applications.
- Use PodMonitor for background workers.
- Automatically provision Grafana dashboards through labelled ConfigMaps generated by the shared Helm chart.
- Define standard alerts using PrometheusRule with configurable thresholds.
- Route alerts through Alertmanager based on squad ownership and severity.
- Use a CloudWatch exporter to monitor SQS queue depth and message age.
- Configure short metrics retention and appropriate resource limits.

#### Monitoring Storage

**Decision**

Use encrypted Amazon EBS gp3 persistent volumes for Prometheus and
Grafana, provisioned dynamically through the AWS EBS CSI driver.

Terraform manages the EBS CSI managed add-on and its dedicated IAM
role through EKS Pod Identity.

Helm and Argo CD manage the monitoring StorageClass and persistent
volume claims through the GitOps repository.

| Component | Configuration |
|---|---|
| EBS CSI driver | AWS-managed EKS add-on |
| Authentication | EKS Pod Identity |
| StorageClass | monitoring-gp3 |
| Volume type | gp3 |
| Encryption | Enabled |
| Prometheus storage | 10 GiB |
| Grafana storage | 5 GiB |
| Prometheus retention | 2 days or 1 GB |
| Access mode | ReadWriteOnce |
| Volume binding | WaitForFirstConsumer |
| Reclaim policy | Delete |

**Reasoning**

Prometheus requires storage for historical metrics, while Grafana
requires storage for its database and configuration.

Persistent volumes allow monitoring data to survive pod restarts,
rescheduling within the same availability zone and application upgrades.

The Delete reclaim policy supports the platform's teardown requirements
by allowing dynamically provisioned EBS volumes to be deleted when their
persistent volume claims are removed.

Dashboards and alert rules remain version-controlled in Git and are
provisioned through Argo CD.

**Alternatives considered**

- Ephemeral storage using emptyDir. This reduces storage costs but loses
  monitoring data when pods are replaced.
- AWS-managed Prometheus and Grafana. These reduce operational overhead
  but introduce additional managed service costs.
- EBS volumes with a Retain reclaim policy. These preserve data after
  claim deletion but require manual cleanup and risk ongoing charges.

**Cost**

The monitoring stack provisions 15 GiB of gp3 storage in eu-west-2.

Using an estimated rate of $0.0928 per GB-month:

| Component | Storage | Estimated monthly cost |
|---|---|---|
| Prometheus | 10 GiB | $0.93 |
| Grafana | 5 GiB | $0.46 |
| Total | 15 GiB | $1.39 |

The estimate assumes continuous provisioning for a full month using
baseline gp3 performance.

Actual costs depend on how long the volumes remain provisioned.
Regular teardown reduces storage costs.

Reference: [AWS EBS pricing](https://aws.amazon.com/ebs/pricing/).

**Trade-offs**

- Persistent storage introduces additional AWS costs.
- EBS volumes are availability-zone specific.
- The EBS CSI driver requires dedicated IAM permissions.
- Monitoring history is lost following successful teardown.
- The storage configuration does not provide backups or high availability.

**Teardown**

Remove monitoring workloads and their persistent volume claims while
the EKS cluster and EBS CSI driver are still operational.

The Delete reclaim policy allows the CSI driver to remove the underlying
EBS volumes.

Follow the [teardown guide](teardown.md) and verify that no unused
volumes remain before completing infrastructure destruction.

**Verification**

After a fresh deployment:

1. Confirm the EBS CSI managed add-on is active.
2. Confirm both monitoring persistent volume claims are Bound.
3. Confirm the underlying EBS volumes are encrypted gp3 volumes.
4. Confirm the service dashboard displays live metrics in Grafana.
5. Confirm at least one Prometheus alert rule is visible in Grafana.

After teardown, run the following command and confirm that no unused
EBS volumes remain.

    bash scripts/verify-clean.sh --only volumes

#### Application Monitoring

| Metric | HTTP Application | Background Worker |
|---|---|---|
| CPU utilisation | Yes | Yes |
| Memory utilisation | Yes | Yes |
| Available replicas | Yes | Yes |
| Container restarts | Yes | Yes |
| HTTP request rate | Yes | No |
| HTTP error rate | Yes | No |
| Request latency | Yes | No |
| Message processing failures | No | Yes |
| Queue depth | No | Yes |
| Oldest message age | No | Yes |

Application-level metrics require instrumentation within the application.

#### Monitoring Flow

```text
Application Metrics
        |
        v
    Prometheus <----- Grafana queries metrics
        |
        v
    Alertmanager
        |
        v
  Squad Notifications
```

#### SQS Monitoring

```text
Amazon SQS
    |
    v
CloudWatch
    |
    v
CloudWatch Exporter
    |
    v
Prometheus
```

#### Alert Ownership

Alerts include labels identifying the responsible squad and affected service.

| Label | Example |
|---|---|
| team | analytics |
| service | click-worker |
| environment | prod |
| severity | critical |

Alertmanager uses these labels to route notifications to the appropriate engineering squad.

#### Reasoning

Centralised monitoring provides consistent operational visibility across all squads.

Automated dashboard and alert provisioning ensures services are monitored from their initial deployment without requiring developers to configure monitoring manually.

Queue-specific metrics provide visibility into background workers beyond standard Kubernetes health checks.

#### Alternatives & Trade-offs

- AWS managed monitoring reduces maintenance overhead but introduces additional service costs.
- Self-managed Prometheus and Grafana provide greater configuration control but require operational maintenance.
- A single Prometheus instance reduces resource consumption but introduces a single point of failure within the monitoring stack.
- Short metrics retention reduces storage requirements but limits historical analysis.
- CloudWatch metric collection introduces additional API usage and potential costs.

GitOps-based management, controlled retention and appropriate resource limits reduce operational overhead and resource consumption.

---

## 11. Container Image Signing

**Date:** 28 December 2026

**Status:** Accepted

**Decision**

Adopt keyless container image signing using Sigstore Cosign
and GitHub Actions OIDC within the reusable build and push
workflow.

Sign the immutable image digest after publishing to Amazon ECR.
Store the signature alongside the image and verify it before
the publishing job completes.

**Reasoning**

An image digest identifies the exact container image content.
It does not independently establish which workflow signed it.

Keyless signing allows the platform to verify the signing
identity without managing long-lived signing keys.

The existing GitHub Actions OIDC configuration and Amazon ECR
infrastructure provide the authentication and registry
capabilities needed for this approach.

Integrating signing into the shared workflow provides consistent
behaviour across service repositories and reduces configuration
required from developers.

**Alternatives considered**

| Option | Benefit | Drawback |
|---|---|---|
| Immutable image digests alone | Simple and already available | No independent signing identity |
| Cosign with managed signing keys | Explicit control over signing keys | Additional key storage and rotation |
| Keyless Cosign signing | Short-lived credentials and workflow identity | Dependency on external signing services |

**Trade-offs**

- No long-lived signing keys to store or rotate.
- Service repositories share a consistent signing process.
- Verification introduces an additional dependency during publishing.
- Incorrect identity configuration can block legitimate builds.
- Signing metadata may be recorded in a public transparency log.

**Validation**

Verify successful signing and signature retrieval using an isolated
ECR repository.

Confirm that unsigned images, incorrect signing identities and
incorrect repository annotations fail verification.

**Related work**

- SPK-03: Container image signing investigation.
- IMG-01: Keyless image signing and verification.

Further implementation details are available in
[supply-chain.md](supply-chain.md).

---

## 1. Developer Self-Service

GitHub Actions will act as the developer front door using the `workflow_dispatch` trigger.

Developers provide:

- Service name and owning team.
- Programming language (Python or Go).
- Service type (web service or queue worker).
- Service description.

The workflow validates the request and generates a repository containing starter application code, a Dockerfile and references to versioned reusable CI/CD workflows.

The application is then handed over to the build and deployment pipelines.

Web services receive an HTTPS endpoint, while queue workers operate without requiring a public endpoint. Both receive monitoring dashboards and alerts.

Progress, failures, repository links and deployment status are reported through GitHub Actions.

### Alternatives and Trade-offs

| Option | Advantages | Disadvantages |
|---|---|---|
| GitHub Actions (chosen) | Existing tooling, quick implementation, low maintenance | Limited interface and customisation |
| Backstage | Rich developer experience, central service catalogue | Additional hosting, development and maintenance |
| Custom CLI | Flexible and terminal-friendly | Requires installation, distribution and version management |

**Justification:** GitHub Actions provides sufficient functionality without introducing unnecessary complexity. A dedicated portal could be introduced later if developer adoption and requirements justify it.

## 2. Reliability and Failure Recovery

The automation must safely handle repeated requests, interruptions and temporary failures.

| Mechanism | Purpose |
|---|---|
| Idempotency | Prevent duplicate repositories and resources. |
| S3 checkpointing | Persist request progress between workflow runs. |
| Reconciliation | Verify actual resources against recorded progress. |
| Bounded retries | Retry temporary failures using exponential backoff. |
| Failure recovery | Resume from the last verified successful stage. |
| Concurrency control | Prevent simultaneous requests from creating duplicates. |

Invalid requests and permanent failures stop the workflow and report actionable errors.

### Checkpoint Locking, Duplicate Prevention and Failure Recovery

- **Checkpointing:** Workflow progress is stored in Amazon S3 so that interrupted or failed provisioning workflows can resume without starting from scratch.

- **Locking:** Concurrent provisioning requests for the same service must be prevented to avoid resource conflicts.

- **Duplicate prevention:** Each service uses a unique identifier. Provisioning operations must be idempotent and check whether resources already exist before creating them.

- **Failure recovery:** Workflows resume from the last verified successful checkpoint and reconcile recorded progress against existing resources.

- **Retry strategy:** Temporary failures are handled using bounded retries with exponential backoff. Permanent failures stop the workflow and report actionable errors.

The exact locking mechanism and checkpoint reconciliation following infrastructure teardown remain subject to confirmation.


### Alternatives and Trade-offs

| Option | Advantages | Disadvantages |
|---|---|---|
| S3 checkpointing (chosen) | Durable, relatively simple and low-cost storage | Requires careful concurrency and conditional update handling |
| DynamoDB | Conditional updates and structured request tracking | Additional service and configuration complexity |
| Local runner storage | Simple to implement | Progress can be lost when the runner terminates |

**Justification:** S3 provides persistent progress storage without introducing a dedicated database. However, checkpoint locking and reconciliation must be implemented correctly.

Bounded retries improve resilience but increase execution time. Permanent failures should not be retried unnecessarily.

## 3. AWS Resource Requests

Developers request S3 buckets and SQS queues through reviewed pull requests.

### Provisioning workflow

1. Developer submits a resource request through a PR.
2. Automated checks validate ownership, configuration and resource limits.
3. Terraform generates a plan.
4. The plan is published on the PR.
5. An independent reviewer approves the changes.
6. Branch protection enforces approval requirements.
7. Merging triggers Terraform apply.
8. The provisioning result is reported to the developer.

Terraform uses approved modules, remote state and state locking to manage resources consistently.

### Alternatives and Trade-offs

| Option | Advantages | Disadvantages |
|---|---|---|
| Reviewed PRs (required) | Auditable, version-controlled and independently approved | Approval introduces waiting time |
| Direct automated provisioning | Faster resource creation | Greater risk of unreviewed changes |
| Manual AWS console provisioning | Straightforward for individual requests | Configuration drift, inconsistent resources and manual effort |

**Justification:** Reviewed PRs satisfy the project requirements and Amara's security concerns. The additional approval time is an acceptable trade-off for accountability and reduced security risk.

The team must establish how to ensure the applied Terraform changes match the reviewed changes.

## 4. Access and Security

### Pipeline authentication

GitHub Actions authenticates to AWS using OIDC and temporary credentials rather than long-lived AWS access keys.

### Provisioning permissions

The provisioning IAM role operates under least privilege and an approved permissions boundary.

The pipeline must:

- Provision only approved resources and configurations.
- Require approved boundaries on newly created application roles.
- Be prevented from removing, replacing or weakening those boundaries.
- Have restricted IAM role creation, assumption and passing permissions.
- Be prevented from granting unauthorised access to other teams' resources.

### Application permissions

Each service receives a dedicated Kubernetes Service Account associated with a restricted IAM role through EKS Pod Identity.

**Access flow:**

Service Pod → Service Account → EKS Pod Identity → Service IAM role → Own S3 bucket / SQS queue

Applications receive automatically refreshed temporary credentials and can access only their authorised resources.

Provisioning permissions remain separate from application runtime permissions.

### Alternatives and Trade-offs

| Option | Advantages | Disadvantages |
|---|---|---|
| OIDC (required) | Temporary credentials, no manually stored AWS keys | Requires correctly configured IAM trust policies |
| Long-lived AWS keys | Simple initial configuration | Credential exposure and rotation risks |
| Per-service IAM roles (chosen) | Least privilege, isolation and reduced blast radius | More IAM roles and associations to manage |
| Shared IAM role | Fewer identities to maintain | Increased cross-service security risk |
| EKS Pod Identity (required) | Temporary credentials and straightforward EKS integration | Requires the Pod Identity Agent and correct workload associations |
| IRSA | Established OIDC-based Kubernetes authentication | Additional OIDC provider and trust configuration |

**Justification:** Separate identities and temporary credentials reduce the impact of compromised applications. Permissions boundaries provide additional protection against privilege escalation.

The additional IAM management complexity is acceptable because role creation and configuration will be automated.

## 5. Security and Cost Safeguards

- Validate requests and verify team ownership.
- Restrict requests to approved S3 and SQS configurations.
- Block public S3 access.
- Enforce resource quotas and configuration limits.
- Restrict cross-team access through IAM and Kubernetes RBAC.
- Tag resources with team, service, environment and cost centre where supported.
- Monitor spending through AWS budget alerts.
- Integrate with the platform teardown process.

### Trade-offs

Strict validation and resource limits reduce security risks and unnecessary spending but may restrict developers with unusual requirements.

An approved exception process could provide flexibility without weakening the standard Golden Path.

Budget alerts provide spending visibility but do not automatically prevent overspending. Preventive restrictions and teardown are therefore also required.


### AWS Cost Estimate

The total AWS budget for the project is $200. The initial
estimate focuses on the development environment in the
London region (eu-west-2).

The AWS Pricing Calculator initially produced an estimate
of $222.62 using mixed monthly and custom usage durations.
Some infrastructure services were calculated using 730
running hours per month.

The costs have been adjusted for the remaining three weeks
of development, using 120 billable hours as a planning
baseline for temporary infrastructure.

| AWS Resource | Estimated Cost (USD) |
|---|---:|
| EC2 (1 x t3.medium) | $5.66 |
| EBS (20 GB gp3) | $0.30 |
| EKS Control Plane | $12.00 |
| Regional NAT Gateway | $18.00 |
| NAT Data Processing | $0.50 |
| NAT Public IPv4 Addresses | $1.80 |
| Network Load Balancer | $3.18 |
| NLB Traffic Processing | $0.06 |
| NLB Public IPv4 Addresses | $1.80 |
| S3 | $0.03 |
| ECR | $0.35 |
| SQS | $0.04 |
| Secrets Manager | $1.45 |
| CloudWatch | $1.01 |
| **Total Estimated Cost** | **$46.18** |
| **Project Budget** | **$200.00** |
| **Remaining Unallocated Budget** | **$153.82** |

RDS is not required and has been excluded from the estimate.
Production infrastructure costs will be estimated separately.

### Infrastructure Uptime and Teardown

Three cost-saving options were considered:

1. Run the development infrastructure continuously (24/7).
2. Limit infrastructure usage to weekday working hours.
3. Use a CI/CD Terraform destroy workflow to remove
   temporary infrastructure when idle.

**Decision:** Option 3 has been selected as the primary
cost-saving strategy.

Development infrastructure will be provisioned when needed
and destroyed when no longer required through a CI/CD
Terraform destroy workflow.

Persistent resources, including S3 and ECR, will be retained
between deployments. The Butcher application is also intended
to be retained, with its infrastructure requirements subject
to confirmation.

The destroy workflow must protect persistent resources
and must not affect production or required shared resources.

### Cost Assumptions and Limitations

- Development environment only.
- London region (eu-west-2).
- One t3.medium worker node.
- Three weeks of development, excluding the first week.
- 120 billable hours as the planning baseline.
- Persistent resource storage calculated over 21 days.
- Regional NAT Gateway estimated across three availability zones.
- Storage, traffic and API usage figures are provisional.
- Additional unconfirmed charges and taxes are excluded.

The actual cost depends on infrastructure uptime, resource
usage and the frequency of Terraform destroy operations.

The EBS estimate assumes the volume is deleted during
teardown. If the volume is retained, storage charges
will continue.

The exact destroy workflow trigger and resource retention
configuration remain subject to confirmation.


## 6. Stakeholder Requirements

| Stakeholder | How the architecture addresses their needs |
|---|---|
| Priya — Developer | Simple self-service without manual tickets or Kubernetes configuration. |
| Tom — Senior Developer | Python, Go, web services, workers and configurable templates. |
| Amara — Security | Reviewed AWS changes, least privilege and temporary credentials. |
| Dan — Finance | Resource restrictions, tagging, budget monitoring and teardown. |
| Jas — On-call Engineer | Standardised services, ownership information and monitoring. |
| Kemi — CTO | Fast, secure service creation without unnecessary portal complexity. |

## 7. Team Integration

| Area | Dependencies to agree |
|---|---|
| Infrastructure | Terraform modules, remote state, checkpoint storage, IAM boundaries, OIDC, Pod Identity Agent and teardown. |
| CI/CD | Repository templates, reusable workflow inputs, version tags, image builds, security scanning and GitOps handoff. |
| Deployment | Shared Helm chart, Argo CD ApplicationSets, Service Accounts, namespaces, HTTPS, monitoring and readiness reporting. |

Terraform manages AWS resources, IAM roles and Pod Identity associations.

Helm and Argo CD manage application deployment and Kubernetes Service Accounts.

This separation avoids overlapping resource ownership and unnecessary infrastructure provisioning when applications scale.

## 8. Outstanding Decisions

The following must be agreed before implementation:

- Secure GitHub repository creation permissions.
- Request schema and team ownership validation.
- Checkpoint locking and concurrent request handling.
- Terraform plan and apply consistency.
- Resource quotas and spending limits.
- Exact IAM permissions and boundary enforcement.
- Kubernetes RBAC and namespace isolation.
- Checkpoint reconciliation following teardown.
- Worker readiness and resource approval impact on the 30-minute target.
- Integration contracts between platform components.

## 9. Expected Outcome

A secure, reliable and repeatable developer self-service platform that:

- Reduces service creation time from two weeks to a target of 30 minutes.
- Standardises application creation across teams.
- Recovers from failures without duplicating resources.
- Ensures AWS changes are reviewed and auditable.
- Prevents unnecessary AWS access and limits spending risks.

**Status:** Architecture proposal — pending team agreement, implementation and testing.

## References

- [Golden Path Requirements](https://github.com/codercohq/golden-path)
- [Linkly Company Background](https://github.com/codercohq/golden-path/blob/main/linkly/company.md)
- [Stakeholder Interviews](https://github.com/codercohq/golden-path/blob/main/linkly/interviews.md)
- [Cost Estimate AWS Link](https://calculator.aws/#/estimate?utm_source=chatgpt.com&id=4ec2b98286ced72ed2d09876228e2194cff52ae0)




