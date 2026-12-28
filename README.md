# airgap-k8s-bundle

An air-gapped Kubernetes deployment bundle: offline GitOps, signed images with
SBOMs, Vault, and observability — installable in a customer environment with
**zero internet**. Reference hardware: NVIDIA Jetson Orin Nano (arm64).

> Status: work in progress. v1 (k3s + local registry + ArgoCD + demo app)
> in development; supply-chain layer (cosign/Syft/Kyverno) next.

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
  └─ install.sh ──► k3s (offline) ──► local registry (zot)
                         │                  ▲ images pushed from bundle
                         ├─► ArgoCD ◄── local git repo (in bundle)
                         ├─► Vault (raft) ──► demo app secrets
                         ├─► Prometheus/Grafana
                         └─► Kyverno (require cosign signature + SBOM)
```

Single-node edge/customer-site profile by design. HA variant (3-node k3s,
3-replica Vault raft) is documented in `docs/architecture.md`, not shipped
in v1.

## Quickstart (target flow)

```bash
sha256sum -c bundle.sha256
cosign verify-blob --key cosign.pub bundle.tar.zst
tar --zstd -xf bundle.tar.zst
./scripts/install.sh    # no network required from here on
./scripts/verify.sh     # pods Ready, unsigned image denied, demo app up
```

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
