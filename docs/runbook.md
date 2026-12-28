# Customer install runbook

## v1 (verified on Jetson Orin Nano, JetPack R36.4.4, 2026-12-28)

Prerequisites: arm64 Linux, docker, git, sudo (NOPASSWD or interactive),
~4GB free RAM recommended (ArgoCD slim + k3s on an 8GB node).

1. Copy the repo + pre-staged `artifacts/` to the target (USB/scp).
   Artifacts: `k3s-arm64`, `k3s-airgap-images-arm64.tar.zst`,
   `k3s-install.sh`, `argocd-install.yaml` (pinned versions in install.sh).
   If artifacts are missing and the target is online, install.sh downloads
   them once (staging phase); with artifacts present it is fully offline.
2. `./scripts/install.sh` (idempotent):
   - k3s single-node, `INSTALL_K3S_SKIP_DOWNLOAD=true`, traefik/servicelb/
     metrics-server disabled, containerd mirror for `127.0.0.1:5000`
   - local registry (`registry:2`, arm64) as a docker container on loopback
   - demo FastAPI image built on-device, pushed to the local registry
   - ArgoCD slim (dex/notifications/applicationset removed, resource limits)
   - bare git repo served via `git daemon` on the node; ArgoCD Application
     syncs the demo app from it — no external git
3. `./scripts/verify.sh` — node Ready, all pods Running/Completed, registry
   catalog contains demo-app, ArgoCD Synced/Healthy, /healthz answers.

Note on the offline proof: networking was not disabled on the reference
device (remote access depended on it). The offline path is proven by
pre-staged artifacts + skip-download install; the airplane-mode test is
part of the v2 demo.

## v2 (verified on Jetson Orin Nano, 2026-12-28)

install.sh additionally: git daemon as systemd unit
(`airgap-git-daemon.service`, enabled at boot); Vault 1.19 single-node raft
(`k8s/vault.yaml`) bootstrapped by `scripts/vault-bootstrap.sh`;
Prometheus (2d/512MB retention) + Grafana slim (`k8s/monitoring.yaml`,
dashboard "Airgap demo" provisioned); cosign signing + Syft SBOM attestation
of the demo image; Kyverno admission controller (only) with
`require-signed-images` Enforce policy for local-registry images.

### Vault unseal and key custody

- Init: Shamir 3 shares, threshold 2. Init material (unseal keys + root
  token) is written ONLY to `/root/.airgap-vault-init.json` (mode 600) on the
  node. It is never printed or committed.
- After any Vault pod restart it comes up sealed: re-run
  `scripts/vault-bootstrap.sh` (idempotent) or unseal manually with 2 shares:
  `kubectl -n vault exec deploy/vault -- vault operator unseal <share>`.
- Customer hand-over: split the 3 shares between two custodians, rotate the
  root token, then delete `/root/.airgap-vault-init.json`. Same for the
  cosign private key in `/root/.airgap-cosign/` — whoever holds it can sign
  images the cluster will accept; treat it like a release-signing key.
- Demo app reads `secret/demo` via Kubernetes auth (SA `demo-app`, policy
  `demo-read`, read-only). `/secret-status` reports presence, never the value.
- Grafana admin password is generated at install and stored ONLY in
  `/root/.airgap-grafana-admin-password` (mode 600) on the node and the
  `grafana-admin` secret. Hand it to the customer over a secure channel
  and rotate it at hand-over; there is no shipped default.

### Admission proof (2026-12-28)

Unsigned image pushed to the local registry and run as a pod was denied:
`require-signed-images: verify-cosign-signature: 'failed to verify image
127.0.0.1:5000/unsigned-test:v1: ... no signatures found'`. The signed demo
pod recreates normally; Kyverno mutates its image to the verified digest.
Note: signatures are verified offline against the bundle public key with
`rekor.ignoreTlog: true` — no transparency log exists in an air gap.

### Signed bundle

`scripts/build-bundle.sh` exports all runtime images to `artifacts/images/`,
packages repo+artifacts into `dist/bundle.tar.zst`, writes `bundle.sha256`
and a cosign blob signature, and verifies both before finishing.

### In-cluster TLS (site-local CA)

All listeners are HTTPS with certs from a CA generated on the node by
`scripts/gen-certs.sh`: Vault, local registry, ArgoCD server, Grafana,
Prometheus, demo app. Clients pin the CA (`policies/ca.crt`, shipped in
the signed bundle): containerd/docker for the registry, Kyverno + cosign
for signature fetches, demo app for Vault, Prometheus scrape config,
Grafana datasource.

- Custody: CA key + leaf keys in `/root/.airgap-ca/` (700/600), never in
  git or the bundle. Whoever holds `ca.key` can mint certs every client
  trusts — treat like the cosign key; at hand-over either transfer it to
  the customer's custodian or rotate the CA (below) under their control.
- Leaf rotation (expiry is 2 years; verify.sh warns under 30 days):
  delete `/root/.airgap-ca/<name>.crt` + `.key`, re-run `install.sh`.
  Secrets re-apply and affected pods roll; Vault seals on restart —
  `vault-bootstrap.sh` unseals.
- CA rotation: remove `/root/.airgap-ca/` entirely, re-run `install.sh`
  (new CA, all leafs re-issued, k3s restarts for registry trust), then
  redistribute the new `policies/ca.crt` to external clients.
- Remaining plaintext, by design: read-only `git://` GitOps transport
  (manifests only, no secrets; integrity via signed bundle + digest
  pinning + admission) and ArgoCD internal redis/repo-server gRPC.
