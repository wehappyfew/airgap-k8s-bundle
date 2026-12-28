#!/usr/bin/env bash
# Vault init (Shamir 3 shares / threshold 2) + unseal + k8s auth + demo secret.
# Init material (unseal keys + root token) is stored ONLY in a root-only file
# on the node: /root/.airgap-vault-init.json (mode 600). Never printed, never
# committed. On a customer site, split shares between two custodians and
# delete the file after hand-over (see docs/runbook.md).
set -euo pipefail
export KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
INIT_FILE=/root/.airgap-vault-init.json
vexec() { kubectl -n vault exec deploy/vault -- "$@"; }

initialized=$(vexec vault status -format=json 2>/dev/null | jq -r .initialized || true)
if [ "$initialized" != "true" ]; then
  echo "==> initializing Vault (Shamir 3/2), keys -> $INIT_FILE (root-only)"
  vexec vault operator init -key-shares=3 -key-threshold=2 -format=json \
    | sudo install -m 600 /dev/stdin "$INIT_FILE"
fi
sealed=$(vexec vault status -format=json 2>/dev/null | jq -r .sealed || true)
if [ "$sealed" = "true" ]; then
  echo "==> unsealing Vault"
  for i in 0 1; do
    key=$(sudo jq -r ".unseal_keys_b64[$i]" "$INIT_FILE")
    vexec vault operator unseal "$key" >/dev/null
  done
fi
ROOT_TOKEN=$(sudo jq -r .root_token "$INIT_FILE")
vrun() { kubectl -n vault exec deploy/vault -- env VAULT_TOKEN="$ROOT_TOKEN" "$@"; }
vrun vault secrets list -format=json | jq -e '."secret/"' >/dev/null \
  || vrun vault secrets enable -path=secret kv-v2 >/dev/null
vrun vault auth list -format=json | jq -e '."kubernetes/"' >/dev/null \
  || vrun vault auth enable kubernetes >/dev/null
vrun vault write auth/kubernetes/config \
  kubernetes_host="https://kubernetes.default.svc" >/dev/null
printf 'path "secret/data/demo" { capabilities = ["read"] }\n' \
  | kubectl -n vault exec -i deploy/vault -- env VAULT_TOKEN="$ROOT_TOKEN" \
      vault policy write demo-read - >/dev/null
vrun vault write auth/kubernetes/role/demo \
  bound_service_account_names=demo-app bound_service_account_namespaces=demo \
  policies=demo-read ttl=1h >/dev/null
if ! vrun vault kv get secret/demo >/dev/null 2>&1; then
  vrun vault kv put secret/demo message="$(openssl rand -hex 16)" >/dev/null
  echo "==> demo secret written to Vault KV (value not shown)"
fi
vexec vault status -format=json | jq -c '{initialized,sealed,version}'
echo "==> Vault bootstrap complete"
