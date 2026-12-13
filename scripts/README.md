# CHT-01 — Local Kubernetes Test Environment

## Overview

This local test environment uses Kind (Kubernetes in Docker)
and Argo CD to allow engineers to test Kubernetes workloads
and GitOps configurations locally without using the team's
AWS budget.

## Files

| File | Purpose |
|---|---|
| `dev-cluster.sh` | Creates the local Kubernetes cluster and installs Argo CD. |
| `delete-cluster.sh` | Deletes the local Kubernetes cluster. |

## Prerequisites

Ensure the following tools are installed:

- Docker
- Kind
- kubectl
- Bash
- Git

Docker must be running before executing the scripts.

An internet connection is required to download container
images and Argo CD installation files.

## Create the Local Cluster

From the root of the Golden Path repository, run:

```bash
./scripts/dev-cluster.sh
```

The script automatically:

- Checks that the required tools are installed.
- Checks that Docker is running.
- Creates a Kind cluster named `charlie-dev`.
- Selects the Kubernetes context `kind-charlie-dev`.
- Creates the Argo CD namespace.
- Installs Argo CD.
- Waits for Argo CD deployments and pods to become ready.
- Displays all Kubernetes pods.

**Argo CD version:** The setup script installs Argo CD v3.2.0 using a pinned release manifest. This ensures the same Argo CD version is used each time the environment is created, improving reproducibility.

## Verify the Installation

Check that the cluster exists:

```bash
kind get clusters
```

Check that the Kubernetes node is ready:

```bash
kubectl --context kind-charlie-dev get nodes
```

Check all Kubernetes pods:

```bash
kubectl --context kind-charlie-dev get pods -A
```

The Kubernetes node should show `Ready`, and all expected
long-running pods should show `Running` with their containers
ready.

## Delete the Local Cluster

From the root of the repository, run:

```bash
./scripts/delete-cluster.sh
```

This deletes the `charlie-dev` cluster and its local workloads
and data without deleting other existing Kind clusters.

Verify the deletion:

```bash
kind get clusters
```

The `charlie-dev` cluster should no longer appear.

If no other Kind clusters exist, the cluster list should be empty.

## What Can Be Tested Locally?

- Kubernetes pods, deployments and services.
- Kubernetes manifests and Helm charts.
- Argo CD and GitOps configurations.
- Application deployments and basic troubleshooting.
- Monitoring tools such as Prometheus and Grafana.

## Limitations

Kind provides a local Kubernetes environment but does not
fully replicate Amazon EKS.

The following AWS-specific integrations cannot be fully
tested using this local setup:

| AWS feature | Limitation |
|---|---|
| AWS Load Balancers | The local cluster does not provision real AWS load balancers. |
| EKS Pod Identity | Testing this AWS authentication feature requires Amazon EKS. |
| Route 53 | The local setup does not create or configure real AWS DNS records. |

These integrations require separate testing in the approved
AWS environment.

## Troubleshooting

- If Docker is not running, start Docker Desktop and retry.
- If a required tool is missing, install it before running
  the script again.
- If pods are not ready, inspect their status using:

```bash
kubectl --context kind-charlie-dev get pods -A
```

Always use the correct Kubernetes context when troubleshooting
to avoid affecting other environments.

## Validation

Local testing completed:

- Both Bash scripts passed syntax checks.
- Both scripts have executable permissions.
- The `charlie-dev` cluster was created successfully.
- Argo CD was installed successfully.
- The Kubernetes control-plane node was Ready.
- All 16 pods were Running, including 7 Argo CD pods.
- No container restarts were observed.
- The deletion script successfully removed `charlie-dev`.
- The existing `k8s-demo` cluster remained unaffected.

Independent testing by another engineer is pending.
