#!/usr/bin/env bash
set -euo pipefail
umask 077

WORK_DIR=$(mktemp -d)
trap 'rm -rf "$WORK_DIR"' EXIT

export KUBECONFIG="$WORK_DIR/kubeconfig"
export PATH="$WORK_DIR:$PATH"

echo "Installing kubectl"

VERSION=$(curl -fsSL --retry 3 \
  "https://dl.k8s.io/release/stable-${CLUSTER_VERSION}.txt")

URL="https://dl.k8s.io/release/$VERSION/bin/linux/amd64/kubectl"

curl -fsSL --retry 3 "$URL" -o "$WORK_DIR/kubectl"

CHECKSUM=$(curl -fsSL --retry 3 "$URL.sha256")

printf '%s  %s\n' "$CHECKSUM" "$WORK_DIR/kubectl" |
  sha256sum -c -

chmod 700 "$WORK_DIR/kubectl"

echo "Configuring EKS access"

aws eks update-kubeconfig \
  --region eu-west-2 \
  --name linkly-platform

for ATTEMPT in {1..24}; do
  if kubectl get nodes --request-timeout=10s; then
    break
  fi

  if [[ "$ATTEMPT" == 24 ]]; then
    echo "Unable to access the EKS cluster"
    exit 1
  fi

  sleep 5
done

kubectl wait --for=condition=Ready nodes --all --timeout=300s

echo "Installing Argo CD"

kubectl create namespace argocd \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl apply -n argocd --server-side \
  -f https://raw.githubusercontent.com/argoproj/argo-cd/v3.6.7/manifests/install.yaml

kubectl wait -n argocd \
  --for=condition=Available deployment --all \
  --timeout=300s

kubectl rollout status \
  statefulset/argocd-application-controller \
  -n argocd --timeout=300s

echo "Configuring Kubernetes teardown permissions"

GROUP="linkly-platform-teardown"

kubectl create namespace monitoring \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl create clusterrole "$GROUP-read" \
  --verb=get,list,watch \
  --resource=services,persistentvolumes,persistentvolumeclaims \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl create clusterrolebinding "$GROUP-read" \
  --clusterrole="$GROUP-read" \
  --group="$GROUP" \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl create role "$GROUP-read" -n argocd \
  --verb=get,list,watch \
  --resource=applications.argoproj.io,applicationsets.argoproj.io \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl create role "$GROUP-root" -n argocd \
  --verb=delete \
  --resource=applications.argoproj.io \
  --resource-name=root \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl create role "$GROUP-services" -n argocd \
  --verb=delete \
  --resource=applicationsets.argoproj.io \
  --resource-name=services \
  --dry-run=client -o yaml | kubectl apply -f -

for ROLE in "$GROUP-read" "$GROUP-root" "$GROUP-services"; do
  kubectl create rolebinding "$ROLE" -n argocd \
    --role="$ROLE" \
    --group="$GROUP" \
    --dry-run=client -o yaml | kubectl apply -f -
done

kubectl create role "$GROUP-storage" -n monitoring \
  --verb=delete \
  --resource=persistentvolumeclaims \
  --resource-name=monitoring-grafana \
  --resource-name=prometheus-monitoring-kube-prometheus-prometheus-db-prometheus-monitoring-kube-prometheus-prometheus-0 \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl create rolebinding "$GROUP-storage" -n monitoring \
  --role="$GROUP-storage" \
  --group="$GROUP" \
  --dry-run=client -o yaml | kubectl apply -f -

echo "Checking Grafana administrator credentials"

secret=grafana-admin-credentials
existing=$(kubectl get secret "$secret" -n monitoring --ignore-not-found -o name)

if [[ -z "$existing" ]]; then
  claim=$(kubectl get pvc monitoring-grafana -n monitoring --ignore-not-found -o name)
  if [[ -n "$claim" ]]; then
    echo "Grafana storage exists without its Secret. Recover the existing credentials before continuing." >&2
    exit 1
  fi

  openssl rand -hex 32 | tr -d '\n' > "$WORK_DIR/grafana-password"
  test -s "$WORK_DIR/grafana-password"
  kubectl create secret generic "$secret" -n monitoring \
    --from-literal=admin-user=admin \
    --from-file=admin-password="$WORK_DIR/grafana-password"
fi

kubectl get secret "$secret" -n monitoring -o json |
  jq -e '(.data["admin-user"] | length) > 0 and (.data["admin-password"] | length) > 0' >/dev/null ||
  { echo "Grafana credentials are missing or incomplete" >&2; exit 1; }

echo "Configuring GitOps repository"

KEY_FILE="$WORK_DIR/deploy-key"

aws ssm get-parameter \
  --name /golden-path/argocd/gitops-deploy-key \
  --with-decryption \
  --region eu-west-2 \
  --query Parameter.Value \
  --output text > "$KEY_FILE"

test -s "$KEY_FILE"

kubectl create secret generic golden-path-gitops \
  --namespace argocd \
  --from-literal=type=git \
  --from-literal=url=git@github.com:team-charlie-coderco1/golden-path-gitops.git \
  --from-file=sshPrivateKey="$KEY_FILE" \
  --dry-run=client -o json |
  jq '.metadata.labels["argocd.argoproj.io/secret-type"] = "repository"' |
  kubectl apply --server-side -f -

echo "Bootstrapping GitOps root application"

kubectl apply -n argocd \
  -f https://raw.githubusercontent.com/team-charlie-coderco1/golden-path-gitops/main/bootstrap/root-app.yaml

echo "Verifying Argo CD synchronisation"

kubectl wait -n argocd application/root \
  --for=jsonpath='{.status.sync.status}'=Synced \
  --timeout=600s

kubectl get applicationset services -n argocd

for APP in cert-manager external-dns monitoring traefik; do
  kubectl wait -n argocd "application/$APP" \
    --for=jsonpath='{.status.sync.status}'=Synced \
    --timeout=600s

  kubectl wait -n argocd "application/$APP" \
    --for=jsonpath='{.status.health.status}'=Healthy \
    --timeout=600s
done

kubectl get applications -n argocd
kubectl get applicationsets -n argocd

echo "Argo CD bootstrap completed successfully"
