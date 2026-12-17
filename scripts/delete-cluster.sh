#!/usr/bin/env bash
set -euo pipefail

CLUSTER_NAME="charlie-dev"

# Check whether the cluster exists
if kind get clusters | grep -Fxq "$CLUSTER_NAME"; then
  echo "Deleting Kubernetes cluster: $CLUSTER_NAME"
  kind delete cluster --name "$CLUSTER_NAME"
else
  echo "Cluster does not exist. Nothing to delete."
fi

# Show remaining Kind clusters
echo "Remaining Kind clusters:"
kind get clusters