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

## v2 (planned)

Vault init/unseal (Shamir shares split between two custodians),
Prometheus/Grafana, Kyverno admission (unsigned image denied), signed
bundle checksums, Grafana hand-over.
