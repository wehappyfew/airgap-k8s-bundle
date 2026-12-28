# Customer install runbook (no internet)

1. Copy bundle to target (USB/scp). Verify: `sha256sum -c bundle.sha256`,
   `cosign verify-blob --key cosign.pub bundle.tar.zst`.
2. Extract, run `./scripts/install.sh` (idempotent; safe to re-run).
3. Vault init/unseal per printed instructions; store Shamir shares offline,
   split between two custodians.
4. `./scripts/verify.sh` — all pods Ready, demo app answers, unsigned image
   is denied by admission policy.
5. Hand over: Grafana URL, Vault unseal procedure, bundle version + checksums.
