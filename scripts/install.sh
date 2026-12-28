#!/usr/bin/env bash
# Air-gapped install: k3s -> registry -> ArgoCD -> Vault -> policies -> demo app.
# Idempotent. Requires: bundle extracted, no network.
set -euo pipefail
echo "TODO v1: offline k3s install (INSTALL_K3S_SKIP_DOWNLOAD=true)"
echo "TODO v1: start zot registry, push images from bundle tarballs"
echo "TODO v1: bootstrap ArgoCD from local git repo"
echo "TODO v2: Vault raft init/unseal, Kyverno policies, observability"
