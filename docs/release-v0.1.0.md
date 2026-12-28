# airgap-k8s-bundle v0.1.0

First public release. An air-gapped Kubernetes deployment bundle for a
single arm64 edge node (reference: NVIDIA Jetson Orin Nano), verified on
hardware 2026-12-28.

## What's in it

- **Offline k3s** v1.37.4+k3s1 installed from pre-staged artifacts
  (`INSTALL_K3S_SKIP_DOWNLOAD=true`, airgap image tarball) — no internet
  needed at install time.
- **Local registry** (`registry:2`, 127.0.0.1:5000) with digest-pinned
  images and a containerd mirror.
- **ArgoCD v3.6.7 (slim)** reconciling a demo FastAPI app from a bare git
  repo on the node (git daemon under systemd) — no external git.
- **Vault 1.19** (raft, Shamir unseal) serving the demo app's secret via
  Kubernetes auth.
- **Prometheus + Grafana (slim)** — demo-app target UP, dashboard
  provisioned.
- **Supply chain** — demo image cosign-signed by digest with a Syft SBOM
  attestation; Kyverno `require-signed-images` in Enforce mode denies
  unsigned local images at admission.
- **Signed bundle** — `scripts/build-bundle.sh` produces
  `bundle.tar.zst` (~939MB) with sha256 checksum and cosign blob
  signature.
- `scripts/verify.sh` — 13 checks, all passing on the reference node;
  RAM ~3.1Gi used / 3.9Gi available of 7.4Gi.
- CI: shellcheck, YAML validation, digest-pin check.

## Verify before installing

```bash
sha256sum -c bundle.sha256
cosign verify-blob --key cosign.pub --signature bundle.tar.zst.sig bundle.tar.zst
```

## Known limitations

Single node (no HA); clean-node from-bundle install, airplane-mode, and
reboot+unseal tests not yet performed (see `docs/clean-install-test.md`);
read-only git:// GitOps transport plaintext (all other listeners HTTPS
from a site-local CA); Kyverno policy scoped to local-registry
images; no backup/restore, upgrade, or key-rotation procedure yet.
Full list in the README "Status & limitations" section and
`docs/threat-model.md`.

## License

Apache-2.0.
