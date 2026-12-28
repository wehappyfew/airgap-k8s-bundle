# airgap-k8s-bundle

An air-gapped Kubernetes deployment bundle: offline GitOps, signed images with
SBOMs, Vault, and observability — installable in a customer environment with
**zero internet**. Reference hardware: NVIDIA Jetson Orin Nano (arm64).

> Status: **v2 verified on Jetson Orin Nano (2026-12-28)** — k3s v1.37.4+k3s1
> installed offline from pre-staged artifacts (`INSTALL_K3S_SKIP_DOWNLOAD=true`),
> local registry, ArgoCD v3.6.7 (slim) reconciling a demo FastAPI app from a
> local git repo (git daemon under systemd), Vault 1.19 (raft, Shamir unseal)
> serving the demo app's secret via Kubernetes auth, Prometheus/Grafana slim
> scraping the demo app, and Kyverno admission enforcing cosign signatures on
> locally-delivered images (signed demo pod runs; unsigned pod is denied).
> Demo image carries a Syft SBOM attestation; `scripts/build-bundle.sh`
> produces a signed, checksummed `bundle.tar.zst`. `scripts/verify.sh`
> passes all checks. RAM on the 8GB node: ~3.4Gi used with the full stack.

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

## Quickstart (v2, verified)

```bash
./scripts/install.sh   # stages pinned artifacts if missing (online once),
                       # then installs k3s offline from them; idempotent
./scripts/verify.sh    # node Ready, pods Running, ArgoCD Synced/Healthy,
                       # Vault unsealed + secret readable, Prometheus target UP,
                       # Grafana ok, unsigned image denied, signature verifies
./scripts/build-bundle.sh  # dist/bundle.tar.zst + sha256 + cosign signature
```

On a customer site the `artifacts/` directory (including image tarballs)
ships inside the signed bundle, so the staging phase finds everything cached
and never touches the network. Verify before installing:
`sha256sum -c bundle.sha256` and `cosign verify-blob --key cosign.pub
--signature bundle.tar.zst.sig bundle.tar.zst`.

## Layout

- `bundle/` — digest-pinned image list (`images.txt`), demo SBOM
- `k8s/` — Vault and monitoring manifests
- `policies/` — Kyverno admission policy + cosign public key
- `docs/` — architecture decisions, install runbook, threat model
- `policies/` — Kyverno admission policies
- `scripts/` — `install.sh`, `verify.sh` (idempotent)
- `.github/workflows/` — CI: build arm64 demo image, sign, SBOM, release bundle

## What this is not

Not a managed platform, not HA, not a substitute for accreditation. It is a
fieldable delivery mechanism with an honest threat model (`docs/threat-model.md`).

## License

Apache-2.0
