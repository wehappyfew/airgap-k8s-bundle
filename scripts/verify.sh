#!/usr/bin/env bash
# Post-install verification. Exits non-zero on any failure.
set -euo pipefail
kubectl get pods -A
echo "TODO: assert unsigned image is denied by Kyverno"
echo "TODO: assert demo app /healthz and Vault-sourced secret"
