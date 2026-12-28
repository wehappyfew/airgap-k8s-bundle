# Clean-install test design

The core claim of this repo is: *copy one signed bundle to a fresh node
with no internet, install, and get a working platform.* That has **not**
been proven yet — v2 was built up incrementally on a node that already
had docker, git, and network access during staging. This document is the
test that proves (or breaks) the claim.

## Options, ranked

### 1. Spare SD card swap on the same Jetson — recommended

Cheapest true test. Flash a spare microSD (≥64GB) with a fresh JetPack
image, swap it into the same Orin Nano, and run the procedure below. The
current card stays untouched as the fallback.

- Cost: one SD card (~€15–25) if not already on hand.
- Proves: fresh-OS install from bundle only, on the exact reference
  hardware, including arm64 images, systemd units, and reboot behaviour.
- Caveat: needs physical access to swap cards and a local console (or
  pre-seeded SSH/Tailscale on the fresh image — but see "networking"
  below; the point is the install must not *need* the network).

### 2. Second Jetson / arm64 board

Same as option 1 without disturbing the working node. Cost: a second
Orin Nano dev kit (~€250+) or a cheaper arm64 board (but then it is no
longer the reference hardware — JetPack-specific quirks go untested).

### 3. Cloud arm64 VM

Hetzner CAX (Ampere) or AWS Graviton instance, fresh Ubuntu arm64,
copy bundle, disable egress (security group / iptables), install.

- Cost: roughly €0.01–0.05/hour for a small instance; a test run is
  well under €1.
- Proves: bundle completeness and offline install on generic arm64
  Linux.
- Does not prove: JetPack/Jetson specifics, SD-card I/O behaviour,
  systemd-on-Jetson quirks. Also docker must be preinstalled or shipped
  in the bundle — on a customer Jetson it comes with JetPack; on a bare
  cloud image it does not, which itself is a finding worth recording.

### 4. QEMU arm64 emulation — not recommended

Full-system arm64 emulation on x86_64 is 10–50× slower; k3s + ArgoCD +
Vault + Kyverno under emulation would take hours and time out in ways
that say nothing about real hardware. (The development VM for this repo
is x86_64 with ~0.5Gi RAM free — it cannot host this test at all.)

## Procedure (option 1)

Prerequisites on the fresh image: docker, git, sudo for the install user
(all present in a stock JetPack image), `zstd` and `jq` if not present
(record as bundle gaps if they must be installed from the network).

1. **Prepare media.** On the build node, produce the release artifacts:
   `bundle.tar.zst`, `bundle.sha256`, `bundle.tar.zst.sig`, `cosign.pub`
   (plus a cosign binary for the target, or verify the signature on a
   separate machine before copy). Copy **only these files** to the fresh
   node (USB stick — that is the customer scenario).
2. **Verify before anything runs.**
   ```bash
   sha256sum -c bundle.sha256
   cosign verify-blob --key cosign.pub \
     --signature bundle.tar.zst.sig bundle.tar.zst
   ```
   Both must pass. Then tamper test: flip one byte in a copy of the
   bundle and confirm verification **fails**.
3. **Cut the network.** Unplug ethernet / disable Wi-Fi. From here on,
   no step may require internet. (Keep a local console attached.)
4. **Extract and install.**
   ```bash
   tar --zstd -xf bundle.tar.zst
   cd airgap-k8s-bundle
   ./scripts/install.sh
   ```
   Watch for any download attempt: the staging phase must find every
   artifact cached in `artifacts/` and never touch the network. Log the
   full output.
5. **Verify.**
   ```bash
   ./scripts/verify.sh   # must be 16/16 PASS, exit 0
   ```
6. **Airplane-mode checks** (network still off):
   - demo app `/healthz` and `/secret-status` answer;
   - ArgoCD application Synced/Healthy; change a value in the local
     gitops repo, confirm ArgoCD reconciles it with no network;
   - unsigned image still DENIED by Kyverno; signed demo pod can be
     deleted and recreated (image pulled from local registry only);
   - Prometheus target UP, Grafana loads.
7. **Reboot test.** Reboot with network still off. After boot:
   - k3s, registry, git daemon come up via systemd;
   - Vault is sealed (expected) — unseal per `docs/runbook.md` with the
     Shamir shares; demo app recovers its secret;
   - `./scripts/verify.sh` passes 16/16 again.
8. **Record results** in this file: date, hardware, JetPack version,
   bundle sha256, install duration, every gap found (missing tool,
   download attempt, manual step) and its fix.

## Pass / fail criteria

Pass requires **all** of: signature+checksum verify (and tamper fails);
install completes with networking disabled and zero download attempts;
`verify.sh` 16/16 before and after reboot+unseal; unsigned image denied;
GitOps change reconciles offline. Anything else is a fail with a named
gap — fix the bundle, rebuild, retest from a re-flashed card.

## Time estimate

Half a day including flashing and one fix-rebuild-retest cycle; ~1 hour
for a clean pass once the bundle is complete.
