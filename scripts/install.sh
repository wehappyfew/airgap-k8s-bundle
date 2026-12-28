#!/usr/bin/env bash
# airgap-k8s-bundle v1 installer — single-node k3s + local registry + ArgoCD
# (slim) reconciling a demo FastAPI app from a local git repo.
#
# Two phases:
#   1. STAGE (needs internet, skipped for artifacts already present):
#      downloads the pinned k3s arm64 binary + airgap image tarball, the
#      ArgoCD install manifest, pulls/builds container images.
#   2. INSTALL (offline): k3s is installed with INSTALL_K3S_SKIP_DOWNLOAD=true
#      from the pre-staged artifacts only — this is the air-gapped path.
#      On a customer site you ship artifacts/ in the bundle and phase 1
#      never touches the network.
#
# Idempotent: safe to re-run. Requires: arm64 Linux, docker, git, sudo.
set -euo pipefail

K3S_VERSION="${K3S_VERSION:-v1.37.4+k3s1}"
ARGOCD_VERSION="${ARGOCD_VERSION:-v3.6.7}"
REGISTRY_IMAGE="${REGISTRY_IMAGE:-registry:2}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ART="$ROOT/artifacts"
GITOPS_BARE="${GITOPS_BARE:-$HOME/airgap-gitops.git}"
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml

mkdir -p "$ART"
log() { echo "==> $*"; }

# ---------- Phase 1: stage artifacts (online only if missing) ----------
stage() { # stage <file> <url>
  if [ -s "$ART/$1" ]; then log "staged (cached): $1";
  else log "downloading: $1"; curl -fL --retry 3 -o "$ART/$1.tmp" "$2" && mv "$ART/$1.tmp" "$ART/$1"; fi
}
stage k3s-arm64 "https://github.com/k3s-io/k3s/releases/download/${K3S_VERSION}/k3s-arm64"
stage k3s-airgap-images-arm64.tar.zst \
  "https://github.com/k3s-io/k3s/releases/download/${K3S_VERSION}/k3s-airgap-images-arm64.tar.zst"
stage k3s-install.sh "https://get.k3s.io"
stage argocd-install.yaml \
  "https://raw.githubusercontent.com/argoproj/argo-cd/${ARGOCD_VERSION}/manifests/install.yaml"
chmod +x "$ART/k3s-arm64" "$ART/k3s-install.sh"

# Local registry image + demo app image (built on-device, arm64 native).
docker image inspect "$REGISTRY_IMAGE" >/dev/null 2>&1 || docker pull "$REGISTRY_IMAGE"
log "registry image arch: $(docker image inspect -f '{{.Architecture}}' "$REGISTRY_IMAGE")"

# ---------- Phase 2: offline install ----------
# containerd mirror for the local registry (plain HTTP on loopback).
sudo mkdir -p /etc/rancher/k3s
sudo tee /etc/rancher/k3s/registries.yaml >/dev/null <<'EOF'
mirrors:
  "127.0.0.1:5000":
    endpoint:
      - "http://127.0.0.1:5000"
EOF

if ! systemctl is-active --quiet k3s 2>/dev/null; then
  log "installing k3s ${K3S_VERSION} (offline, skip-download)"
  sudo install -m 0755 "$ART/k3s-arm64" /usr/local/bin/k3s
  sudo mkdir -p /var/lib/rancher/k3s/agent/images/
  sudo cp "$ART/k3s-airgap-images-arm64.tar.zst" /var/lib/rancher/k3s/agent/images/
  sudo env INSTALL_K3S_SKIP_DOWNLOAD=true INSTALL_K3S_EXEC="server \
    --disable=traefik,servicelb,metrics-server --write-kubeconfig-mode=644" \
    "$ART/k3s-install.sh"
else
  log "k3s already running"
fi
sudo ln -sf /usr/local/bin/k3s /usr/local/bin/kubectl
for i in $(seq 1 90); do
  kubectl get nodes --no-headers 2>/dev/null | grep -q . && break; sleep 2
done
kubectl wait --for=condition=Ready node --all --timeout=180s

# Local registry as a docker container on loopback:5000.
if ! docker ps --format '{{.Names}}' | grep -qx airgap-registry; then
  docker rm -f airgap-registry >/dev/null 2>&1 || true
  docker run -d --name airgap-registry --restart unless-stopped \
    -p 127.0.0.1:5000:5000 -v airgap-registry-data:/var/lib/registry \
    --memory=256m "$REGISTRY_IMAGE" >/dev/null
fi
for i in $(seq 1 30); do curl -sf http://127.0.0.1:5000/v2/ >/dev/null && break; sleep 1; done
log "registry up: $(curl -s http://127.0.0.1:5000/v2/_catalog)"

# Demo app image -> local registry.
docker build -q -t 127.0.0.1:5000/demo-app:v1 "$ROOT/demo-app" >/dev/null
docker push -q 127.0.0.1:5000/demo-app:v1 >/dev/null
log "demo-app image pushed to local registry"

# ArgoCD (slim: no dex / notifications / applicationset on an 8GB edge node).
kubectl get ns argocd >/dev/null 2>&1 || kubectl create ns argocd
kubectl apply --server-side --force-conflicts -n argocd -f "$ART/argocd-install.yaml" >/dev/null
kubectl -n argocd delete deploy argocd-dex-server argocd-notifications-controller \
  argocd-applicationset-controller --ignore-not-found >/dev/null
# Resource budget for 8GB total RAM.
kubectl -n argocd set resources statefulset argocd-application-controller \
  --requests=cpu=250m,memory=256Mi --limits=cpu=750m,memory=640Mi >/dev/null
kubectl -n argocd set resources deploy argocd-repo-server \
  --requests=cpu=100m,memory=128Mi --limits=cpu=500m,memory=384Mi >/dev/null
kubectl -n argocd set resources deploy argocd-server \
  --requests=cpu=100m,memory=128Mi --limits=cpu=400m,memory=320Mi >/dev/null
kubectl -n argocd set resources deploy argocd-redis \
  --requests=cpu=50m,memory=64Mi --limits=cpu=250m,memory=160Mi >/dev/null
for d in argocd-server argocd-repo-server argocd-redis; do
  kubectl -n argocd rollout status deploy/"$d" --timeout=300s
done
kubectl -n argocd rollout status statefulset/argocd-application-controller --timeout=300s

# Local git repo (bare) served over git:// — ArgoCD never leaves the site.
if [ ! -d "$GITOPS_BARE" ]; then
  tmp="$(mktemp -d)"; cp -r "$ROOT/gitops/." "$tmp/"
  git -C "$tmp" init -q -b main
  git -C "$tmp" -c user.email=airgap@local -c user.name=airgap add -A
  git -C "$tmp" -c user.email=airgap@local -c user.name=airgap commit -qm "demo-app manifests"
  git clone -q --bare "$tmp" "$GITOPS_BARE"; rm -rf "$tmp"
  touch "$GITOPS_BARE/git-daemon-export-ok"
fi
if ! pgrep -f "git daemon.*9418" >/dev/null; then
  git daemon --reuseaddr --export-all --port=9418 \
    --base-path="$(dirname "$GITOPS_BARE")" --detach
fi
NODE_IP="$(hostname -I | awk '{print $1}')"
log "gitops repo: git://${NODE_IP}:9418/$(basename "$GITOPS_BARE")"

kubectl get ns demo >/dev/null 2>&1 || kubectl create ns demo
kubectl apply -f - >/dev/null <<EOF
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: demo-app
  namespace: argocd
spec:
  project: default
  source:
    repoURL: git://${NODE_IP}:9418/$(basename "$GITOPS_BARE")
    targetRevision: main
    path: .
  destination:
    server: https://kubernetes.default.svc
    namespace: demo
  syncPolicy:
    automated: {prune: true, selfHeal: true}
EOF

log "waiting for ArgoCD sync..."
for i in $(seq 1 90); do
  s="$(kubectl -n argocd get application demo-app \
    -o jsonpath='{.status.sync.status}/{.status.health.status}' 2>/dev/null || true)"
  [ "$s" = "Synced/Healthy" ] && break; sleep 4
done
log "application state: ${s:-unknown}"
kubectl get pods -A
log "install complete — run scripts/verify.sh"
