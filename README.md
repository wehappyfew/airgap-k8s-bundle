# airgap-k8s-bundle

An air-gapped Kubernetes deployment bundle: offline GitOps, signed images with
SBOMs, Vault, and observability — installable in a customer environment with
**zero internet**. Reference hardware: NVIDIA Jetson Orin Nano (arm64).

> Status: **v1 verified on Jetson Orin Nano (2026-12-28)** — k3s v1.37.4+k3s1
> installed offline from pre-staged artifacts (`INSTALL_K3S_SKIP_DOWNLOAD=true`),
> local registry, ArgoCD v3.6.7 (slim) reconciling a demo FastAPI app from a
> local git repo; `scripts/verify.sh` passes (node Ready, pods Running,
> app Synced/Healthy, /healthz ok). v2 next: Vault, Prometheus/Grafana,
> cosign/Syft/Kyverno admission, signed bundle build.

## Why

Defence, space and critical-infrastructure customers often cannot give a
vendor internet access on site. This repo is a reproducible answer to
"how do you deliver and operate a platform there anyway?":

- **Offline install** from a single signed bundle (USB/scp), checksum- and
  signature-verified before anything runs.
- **GitOps without external git** — ArgoCD reconciles from a local repository
  shipped in the bundle.
- **Supply-chain enforcement** — every image carries an SBOM (Syft) and a
  cosign signature; Kyverno admission rejects unsigned workloads.
- **Secrets on site** — Vault (raft, Shamir unseal), no cloud KMS dependency.
- **Observability on site** — Prometheus/Grafana sized for edge hardware.

## Architecture

```
bundle.tar.zst (signed, checksummed)
  └─ install.sh ──► k3s (offline) ──► local registry (registry:2)
                         │                  ▲ images pushed from bundle
                         ├─► ArgoCD ◄── local git repo (in bundle)
                         ├─► Vault (raft) ──► demo app secrets
                         ├─► Prometheus/Grafana
                         └─► Kyverno (require cosign signature + SBOM)
```

Single-node edge/customer-site profile by design. HA variant (3-node k3s,
3-replica Vault raft) is documented in `docs/architecture.md`, not shipped
in v1.

## Quickstart (v1, verified)

```bash
./scripts/install.sh   # stages pinned artifacts if missing (online once),
                       # then installs k3s offline from them; idempotent
./scripts/verify.sh    # node Ready, pods Running, ArgoCD Synced/Healthy,
                       # demo-app /healthz answers
```

On a customer site the `artifacts/` directory ships inside the bundle, so the
staging phase finds everything cached and never touches the network. Signed
bundle packaging (`bundle.tar.zst` + checksums + cosign) is v2.

## Layout

- `bundle/` — image list (pinned digests) and bundle build scripts
- `docs/` — architecture decisions, install runbook, threat model
- `policies/` — Kyverno admission policies
- `scripts/` — `install.sh`, `verify.sh` (idempotent)
- `.github/workflows/` — CI: build arm64 demo image, sign, SBOM, release bundle

## What this is not

Not a managed platform, not HA, not a substitute for accreditation. It is a
fieldable delivery mechanism with an honest threat model (`docs/threat-model.md`).

## License

Apache-2.0
