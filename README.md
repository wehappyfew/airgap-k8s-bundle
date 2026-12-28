# airgap-k8s-bundle

[![CI](https://github.com/wehappyfew/airgap-k8s-bundle/actions/workflows/ci.yml/badge.svg)](https://github.com/wehappyfew/airgap-k8s-bundle/actions/workflows/ci.yml)
[![License: Apache-2.0](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)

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
> produces a signed, checksummed `bundle.tar.zst`. All in-cluster listeners
> (Vault, registry, ArgoCD, Grafana, Prometheus, demo app) serve HTTPS from
> a site-local CA generated at install; Grafana admin password is generated,
> not a shipped default. `scripts/verify.sh` passes 16/16 checks.
> RAM on the 8GB node: ~3.0Gi used / 4.1Gi available with the full stack.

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
- **TLS everywhere in-cluster** — site-local CA, pre-generated certs, clients
  pin the CA; no plaintext listeners, no ACME/cert-manager to reach.
- **Observability on site** — Prometheus/Grafana sized for edge hardware.

## Demo

Real captured output from the Jetson (2026-12-28): `verify.sh` PASS,
then Kyverno denying an unsigned image at admission.

![verify.sh 16/16 and unsigned-pod denial](docs/demo.svg)

## Architecture

![Architecture](docs/architecture.svg)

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

- `bundle/` — digest-pinned image list (`images.txt`)
- `demo-app/` — demo FastAPI workload (signed image, SBOM attested)
- `gitops/` — ArgoCD Application for the demo app
- `k8s/` — Vault and monitoring manifests
- `policies/` — Kyverno admission policy + cosign public key
- `docs/` — architecture decisions + diagram, install runbook, threat model,
  clean-install test design, release notes
- `scripts/` — `install.sh`, `verify.sh`, `build-bundle.sh`,
  `vault-bootstrap.sh`, `gen-certs.sh` (idempotent)
- `.github/workflows/` — CI: shellcheck, YAML validation, digest-pin check

## Status & limitations

Verified on one Jetson Orin Nano (2026-12-28): offline k3s install from
pre-staged artifacts, local registry, ArgoCD from local git, Vault secret
delivery, Prometheus/Grafana, cosign+SBOM+Kyverno admission (unsigned
denied), signed bundle build, in-cluster TLS (site-local CA), `verify.sh` 16/16.

Not yet proven / known limits:

- **No clean-node install test yet** — the bundle has not been installed
  from scratch on a fresh OS using only `bundle.tar.zst`. Test design:
  `docs/clean-install-test.md`.
- **No airplane-mode test** — networking was never disabled during
  verification (remote access depended on it); offline is proven via
  pre-staged artifacts + skip-download flags, not by pulling the cable.
- **No reboot test** — Vault unseal after reboot follows the runbook
  procedure but has not been exercised end to end.
- **Single node** — no HA; the node is a single point of failure. HA
  variant is documented, not shipped.
- **Remaining plaintext paths** — read-only `git://` GitOps transport and
  ArgoCD internal redis/repo-server gRPC (manifests/internal only, no
  secrets); all user/secret-bearing listeners are HTTPS.
- **Admission policy scope** — Kyverno enforces signatures on
  local-registry images (`127.0.0.1:5000/*`); upstream system images are
  digest-pinned but not signature-verified at admission.
- No backup/restore, upgrade-path, or key-rotation procedure shipped yet
  (see `docs/threat-model.md`).

## What this is not

Not a managed platform, not HA, not a substitute for accreditation. It is a
fieldable delivery mechanism with an honest threat model (`docs/threat-model.md`).

## License

Apache-2.0 — see [LICENSE](LICENSE).
