#!/usr/bin/env bash
# airgap-k8s-bundle v2 installer — single-node k3s + local registry (HTTPS) +
# ArgoCD (slim, TLS) + Vault (raft/Shamir, TLS) + Prometheus/Grafana (TLS) +
# Kyverno cosign admission, reconciling a demo FastAPI app (TLS) from a local
# git repo. All in-cluster listeners use certs from a site-local CA generated
# by scripts/gen-certs.sh (pre-generated, no cert-manager — see
# docs/architecture.md).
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
VAULT_IMAGE="${VAULT_IMAGE:-hashicorp/vault:1.19.0}"
PROM_IMAGE="${PROM_IMAGE:-prom/prometheus:v3.2.1}"
GRAFANA_IMAGE="${GRAFANA_IMAGE:-grafana/grafana:11.5.2}"
KYVERNO_VERSION="${KYVERNO_VERSION:-v1.14.2}"
COSIGN_VERSION="${COSIGN_VERSION:-v2.4.3}"
SYFT_VERSION="${SYFT_VERSION:-v1.19.0}"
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
stage kyverno-install.yaml \
  "https://github.com/kyverno/kyverno/releases/download/${KYVERNO_VERSION}/install.yaml"
stage cosign \
  "https://github.com/sigstore/cosign/releases/download/${COSIGN_VERSION}/cosign-linux-arm64"
if [ ! -x "$ART/syft" ]; then
  curl -fsSL "https://github.com/anchore/syft/releases/download/${SYFT_VERSION}/syft_${SYFT_VERSION#v}_linux_arm64.tar.gz" \
    | tar xz -C "$ART" syft
fi
chmod +x "$ART/cosign" "$ART/syft"
chmod +x "$ART/k3s-arm64" "$ART/k3s-install.sh"

# Local registry image + demo app image (built on-device, arm64 native).
for img in "$REGISTRY_IMAGE" "$VAULT_IMAGE" "$PROM_IMAGE" "$GRAFANA_IMAGE" \
           "reg.kyverno.io/kyverno/kyverno:${KYVERNO_VERSION}"; do
  docker image inspect "$img" >/dev/null 2>&1 || docker pull -q "$img" >/dev/null
  log "image $img arch: $(docker image inspect -f '{{.Architecture}}' "$img")"
done

# ---------- Phase 2: offline install ----------
# Site-local CA + per-service TLS certs (keys root-only, CA cert public).
"$ROOT/scripts/gen-certs.sh"
CA_CRT="$ROOT/policies/ca.crt"
# Docker daemon trust for pushing to the HTTPS registry.
sudo mkdir -p /etc/docker/certs.d/127.0.0.1:5000
sudo install -m 644 "$CA_CRT" /etc/docker/certs.d/127.0.0.1:5000/ca.crt
# containerd mirror for the local registry (HTTPS, pinned site CA).
sudo mkdir -p /etc/rancher/k3s
sudo install -m 644 "$CA_CRT" /etc/rancher/k3s/airgap-ca.crt
REGISTRIES_YAML='mirrors:
  "127.0.0.1:5000":
    endpoint:
      - "https://127.0.0.1:5000"
configs:
  "127.0.0.1:5000":
    tls:
      ca_file: /etc/rancher/k3s/airgap-ca.crt'
if [ "$(sudo cat /etc/rancher/k3s/registries.yaml 2>/dev/null)" != "$REGISTRIES_YAML" ]; then
  printf '%s\n' "$REGISTRIES_YAML" | sudo tee /etc/rancher/k3s/registries.yaml >/dev/null
  if systemctl is-active --quiet k3s 2>/dev/null; then
    log "registries.yaml changed — restarting k3s (Vault will seal; bootstrap unseals)"
    sudo systemctl restart k3s
  fi
fi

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
for _ in $(seq 1 90); do
  grep -q . <<<"$(kubectl get nodes --no-headers 2>/dev/null)" && break; sleep 2
done
kubectl wait --for=condition=Ready node --all --timeout=180s

# Local registry as a docker container on loopback:5000, HTTPS with the
# site-CA cert. Recreate if an older plain-HTTP container is running
# (registry data volume is preserved).
if grep -qx airgap-registry <<<"$(docker ps --format '{{.Names}}')" && \
   ! grep -q REGISTRY_HTTP_TLS_CERTIFICATE <<<"$(docker inspect airgap-registry --format '{{json .Config.Env}}')"; then
  log "recreating registry container with TLS (data volume preserved)"
  docker rm -f airgap-registry >/dev/null
fi
if ! grep -qx airgap-registry <<<"$(docker ps --format '{{.Names}}')"; then
  docker rm -f airgap-registry >/dev/null 2>&1 || true
  sudo mkdir -p /root/.airgap-ca/registry
  sudo install -m 644 /root/.airgap-ca/registry.crt /root/.airgap-ca/registry/tls.crt
  sudo install -m 600 /root/.airgap-ca/registry.key /root/.airgap-ca/registry/tls.key
  docker run -d --name airgap-registry --restart unless-stopped \
    -p 127.0.0.1:5000:5000 -v airgap-registry-data:/var/lib/registry \
    -v /root/.airgap-ca/registry:/certs:ro \
    -e REGISTRY_HTTP_TLS_CERTIFICATE=/certs/tls.crt \
    -e REGISTRY_HTTP_TLS_KEY=/certs/tls.key \
    --memory=256m "$REGISTRY_IMAGE" >/dev/null
fi
for _ in $(seq 1 30); do curl -sf --cacert "$CA_CRT" https://127.0.0.1:5000/v2/ >/dev/null && break; sleep 1; done
log "registry up (https): $(curl -s --cacert "$CA_CRT" https://127.0.0.1:5000/v2/_catalog)"

# TLS secrets from the site CA (keys read root-only, piped to kubectl;
# never written to the repo). apply_tls_secret <ns> <name> <cert-name>
apply_tls_secret() {
  kubectl get ns "$1" >/dev/null 2>&1 || kubectl create ns "$1" >/dev/null
  sudo kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml -n "$1" create secret generic "$2" \
    --from-file=tls.crt="/root/.airgap-ca/$3.crt" \
    --from-file=tls.key="/root/.airgap-ca/$3.key" \
    --from-file=ca.crt="/root/.airgap-ca/ca.crt" \
    --dry-run=client -o yaml | kubectl apply -f - >/dev/null
}
apply_ca_secret() { # apply_ca_secret <ns>
  kubectl get ns "$1" >/dev/null 2>&1 || kubectl create ns "$1" >/dev/null
  kubectl -n "$1" create secret generic airgap-ca \
    --from-file=ca.crt="$CA_CRT" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
}
apply_tls_secret vault vault-tls vault
apply_tls_secret monitoring prometheus-tls prometheus
apply_tls_secret monitoring grafana-tls grafana
apply_tls_secret demo demo-app-tls demo-app
apply_ca_secret demo
# Grafana admin password: generated once, root-only on node + k8s secret.
if ! sudo test -f /root/.airgap-grafana-admin-password; then
  openssl rand -hex 16 | sudo install -m 600 /dev/stdin /root/.airgap-grafana-admin-password
  log "Grafana admin password generated -> /root/.airgap-grafana-admin-password (root-only)"
fi
kubectl -n monitoring create secret generic grafana-admin \
  --from-literal=password="$(sudo cat /root/.airgap-grafana-admin-password)" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
log "TLS secrets applied (vault/prometheus/grafana/demo-app + CA)"

# Demo app image -> local registry.
docker build -q -t 127.0.0.1:5000/demo-app:v2 "$ROOT/demo-app" >/dev/null
docker push -q 127.0.0.1:5000/demo-app:v2 >/dev/null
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
# ArgoCD server TLS from the site CA (replaces self-signed), insecure off.
sudo kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml -n argocd create secret tls argocd-server-tls \
  --cert=/root/.airgap-ca/argocd-server.crt --key=/root/.airgap-ca/argocd-server.key \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl -n argocd patch cm argocd-cmd-params-cm --type=merge \
  -p '{"data":{"server.insecure":"false"}}' >/dev/null
kubectl -n argocd rollout restart deploy/argocd-server >/dev/null
for d in argocd-server argocd-repo-server argocd-redis; do
  kubectl -n argocd rollout status deploy/"$d" --timeout=300s
done
kubectl -n argocd rollout status statefulset/argocd-application-controller --timeout=300s

# Local git repo (bare) served over git:// — ArgoCD never leaves the site.
if [ ! -d "$GITOPS_BARE" ]; then
  tmp="$(mktemp -d)"; cp -R "$ROOT/gitops/." "$tmp/"
  git -C "$tmp" init -q -b main
  git -C "$tmp" -c user.email=airgap@local -c user.name=airgap add -A
  git -C "$tmp" -c user.email=airgap@local -c user.name=airgap commit -qm "demo-app manifests"
  git clone -q --bare "$tmp" "$GITOPS_BARE"; rm -rf "$tmp"
  touch "$GITOPS_BARE/git-daemon-export-ok"
else
  tmp="$(mktemp -d)"; git clone -q "$GITOPS_BARE" "$tmp/repo"
  cp -R "$ROOT/gitops/." "$tmp/repo/"
  git -C "$tmp/repo" add -A
  git -C "$tmp/repo" -c user.email=airgap@local -c user.name=airgap \
    commit -qm "sync demo-app manifests" >/dev/null 2>&1 || true
  git -C "$tmp/repo" push -q origin main; rm -rf "$tmp"
fi
# git daemon as a systemd unit (survives reboot).
sudo tee /etc/systemd/system/airgap-git-daemon.service >/dev/null <<EOF2
[Unit]
Description=Airgap GitOps git daemon (local bare repo for ArgoCD)
After=network.target
[Service]
Type=simple
User=$(id -un)
ExecStart=/usr/lib/git-core/git-daemon --reuseaddr --export-all --port=9418 --base-path=$(dirname "$GITOPS_BARE") --verbose
Restart=on-failure
RestartSec=3
[Install]
WantedBy=multi-user.target
EOF2
sudo systemctl daemon-reload
sudo systemctl enable --now airgap-git-daemon >/dev/null 2>&1 || sudo systemctl restart airgap-git-daemon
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


# ---------- v2: Vault + monitoring ----------
log "applying Vault + monitoring manifests"
kubectl apply -f "$ROOT/k8s/vault.yaml" >/dev/null
kubectl apply -f "$ROOT/k8s/monitoring.yaml" >/dev/null
kubectl -n vault rollout status deploy/vault --timeout=300s
kubectl -n monitoring rollout status deploy/prometheus --timeout=300s
kubectl -n monitoring rollout status deploy/grafana --timeout=300s
"$ROOT/scripts/vault-bootstrap.sh"

# ---------- v2: supply chain (cosign + SBOM + Kyverno) ----------
sudo mkdir -p /root/.airgap-cosign; sudo chmod 700 /root/.airgap-cosign
if ! sudo test -f /root/.airgap-cosign/cosign.key; then
  tmp="$(mktemp -d)"; (cd "$tmp" && COSIGN_PASSWORD="" "$ART/cosign" generate-key-pair >/dev/null 2>&1)
  sudo install -m 600 "$tmp/cosign.key" /root/.airgap-cosign/cosign.key
  sudo install -m 644 "$tmp/cosign.pub" /root/.airgap-cosign/cosign.pub
  cp "$tmp/cosign.pub" "$ROOT/policies/cosign.pub"; rm -rf "$tmp"
  log "cosign keypair generated (private key root-only, public key in policies/)"
fi
DEMO_DIGEST="$(docker image inspect -f '{{index .RepoDigests 0}}' 127.0.0.1:5000/demo-app:v2)"
sudo env COSIGN_PASSWORD="" SSL_CERT_FILE="$CA_CRT" "$ART/cosign" sign --key /root/.airgap-cosign/cosign.key \
  --tlog-upload=false --yes "$DEMO_DIGEST" >/dev/null 2>&1
"$ART/syft" docker:127.0.0.1:5000/demo-app:v2 \
  -o spdx-json="$ROOT/bundle/demo-app.sbom.spdx.json" -q
sudo env COSIGN_PASSWORD="" SSL_CERT_FILE="$CA_CRT" "$ART/cosign" attest --key /root/.airgap-cosign/cosign.key \
  --tlog-upload=false --yes \
  --type spdxjson --predicate "$ROOT/bundle/demo-app.sbom.spdx.json" "$DEMO_DIGEST" >/dev/null 2>&1
log "demo-app signed + SBOM attested: $DEMO_DIGEST"
# Digest-pin the GitOps manifest (Kyverno autogen requires digest for Deployments).
sed -i "s|image: 127.0.0.1:5000/demo-app:v2.*|image: 127.0.0.1:5000/demo-app:v2@${DEMO_DIGEST##*@}|" \
  "$ROOT/gitops/demo-app.yaml"
tmp="$(mktemp -d)"; git clone -q "$GITOPS_BARE" "$tmp/repo"
cp -R "$ROOT/gitops/." "$tmp/repo/"; git -C "$tmp/repo" add -A
git -C "$tmp/repo" -c user.email=airgap@local -c user.name=airgap \
  commit -qm "demo-app digest-pinned" >/dev/null 2>&1 || true
git -C "$tmp/repo" push -q origin main; rm -rf "$tmp"

log "installing Kyverno (admission controller only)"
# Re-run safety: we patch strategy to Recreate below (hostNetwork port
# conflict otherwise); upstream manifest carries rollingUpdate, which
# server-side apply rejects against a Recreate deployment. Flip back first.
if kubectl -n kyverno get deploy kyverno-admission-controller >/dev/null 2>&1; then
  kubectl -n kyverno patch deploy kyverno-admission-controller --type=json \
    -p '[{"op":"replace","path":"/spec/strategy","value":{"type":"RollingUpdate","rollingUpdate":{"maxSurge":1,"maxUnavailable":"40%"}}}]' >/dev/null
fi
kubectl apply --server-side --force-conflicts -f "$ART/kyverno-install.yaml" >/dev/null
kubectl -n kyverno delete deploy kyverno-background-controller \
  kyverno-cleanup-controller kyverno-reports-controller --ignore-not-found >/dev/null
# hostNetwork: admission must reach the loopback registry to fetch signatures.
kubectl -n kyverno patch deploy kyverno-admission-controller --type=json \
  -p '[{"op":"replace","path":"/spec/strategy","value":{"type":"Recreate"}}]' >/dev/null
kubectl -n kyverno patch deploy kyverno-admission-controller --type=strategic \
  -p '{"spec":{"template":{"spec":{"hostNetwork":true,"dnsPolicy":"ClusterFirstWithHostNet"}}}}' >/dev/null
args="$(kubectl -n kyverno get deploy kyverno-admission-controller -o json \
  | jq -c '.spec.template.spec.containers[0].args | map(if test("allowInsecureRegistry") then "--allowInsecureRegistry=false" else . end)')"
kubectl -n kyverno patch deploy kyverno-admission-controller --type=json \
  -p "[{\"op\":\"replace\",\"path\":\"/spec/template/spec/containers/0/args\",\"value\":$args}]" >/dev/null
apply_ca_secret kyverno
# Kyverno fetches signatures from the HTTPS registry: pin the site CA.
kubectl -n kyverno patch deploy kyverno-admission-controller --type=strategic -p '{
  "spec":{"template":{"spec":{
    "volumes":[{"name":"airgap-ca","secret":{"secretName":"airgap-ca"}}],
    "containers":[{"name":"kyverno",
      "env":[{"name":"SSL_CERT_FILE","value":"/etc/airgap/ca.crt"}],
      "volumeMounts":[{"name":"airgap-ca","mountPath":"/etc/airgap","readOnly":true}]}]}}}}' >/dev/null
kubectl -n kyverno set resources deploy kyverno-admission-controller \
  --requests=cpu=100m,memory=128Mi --limits=cpu=500m,memory=384Mi >/dev/null
kubectl -n kyverno rollout status deploy/kyverno-admission-controller --timeout=300s
kubectl apply -f "$ROOT/policies/require-signed-images.yaml" >/dev/null
log "Kyverno require-signed-images policy Enforce (local registry images)"

log "waiting for ArgoCD sync..."
for _ in $(seq 1 90); do
  s="$(kubectl -n argocd get application demo-app \
    -o jsonpath='{.status.sync.status}/{.status.health.status}' 2>/dev/null || true)"
  [ "$s" = "Synced/Healthy" ] && break; sleep 4
done
log "application state: ${s:-unknown}"
kubectl get pods -A
log "install complete — run scripts/verify.sh"
