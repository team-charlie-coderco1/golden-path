#!/usr/bin/env bash
set -euo pipefail

CLUSTER_NAME="charlie-dev"
CONTEXT="kind-${CLUSTER_NAME}"

# Check that required tools are installed
for command_name in docker kind kubectl; do
  if ! command -v "$command_name" >/dev/null 2>&1; then
    echo "Error: $command_name is not installed."
    exit 1
  fi
done

# Check Docker is running
if ! docker info >/dev/null 2>&1; then
  echo "Error: Start Docker Desktop first."
  exit 1
fi

# Create the cluster if it does not exist
if kind get clusters | grep -Fxq "$CLUSTER_NAME"; then
  echo "Cluster already exists."
else
  kind create cluster --name "$CLUSTER_NAME" --wait 120s
fi

# Connect kubectl to our cluster
kubectl config use-context "$CONTEXT"

# Create the namespace for Argo CD
kubectl --context "$CONTEXT" create namespace argocd \
  --dry-run=client -o yaml | kubectl --context "$CONTEXT" apply -f -

# Install Argo CD
kubectl --context "$CONTEXT" apply -n argocd \
  --server-side --force-conflicts \
  -f https://raw.githubusercontent.com/argoproj/argo-cd/v3.2.0/manifests/install.yaml

# Wait for Argo CD deployments to become available
kubectl --context "$CONTEXT" wait -n argocd \
  --for=condition=Available deployment --all \
  --timeout=600s

# Wait for all Argo CD pods to be ready
kubectl --context "$CONTEXT" wait -n argocd \
  --for=condition=Ready pod --all \
  --timeout=600s

# Show all Pods
kubectl --context "$CONTEXT" get pods -A

echo "Local Kind cluster with Argo CD is ready!"