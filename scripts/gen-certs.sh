#!/usr/bin/env bash
# Generate the site-local CA and per-service TLS leaf certificates.
#
# Air-gap friendly: no ACME, no cert-manager controller eating RAM on an
# 8GB edge node — certs are pre-generated at install/staging time with
# openssl only. The CA private key and leaf keys live root-only on the
# node under /root/.airgap-ca (mode 700/600), never in git, never in the
# bundle. The CA certificate (public) is copied to policies/ca.crt so it
# ships in the signed bundle and clients can pin trust to it.
#
# Idempotent: an existing CA is kept; leaf certs are regenerated only if
# missing or expiring within 30 days. Rotation: delete a leaf .crt/.key
# pair (or the whole /root/.airgap-ca for a new CA) and re-run install.sh;
# see docs/runbook.md "TLS CA custody and rotation".
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CA_DIR="${AIRGAP_CA_DIR:-/root/.airgap-ca}"
DAYS_CA=3650
DAYS_LEAF=730

sudo mkdir -p "$CA_DIR"
sudo chmod 700 "$CA_DIR"

if ! sudo test -f "$CA_DIR/ca.key"; then
  echo "==> generating site-local CA (key root-only in $CA_DIR)"
  tmp="$(mktemp -d)"
  openssl genrsa -out "$tmp/ca.key" 4096 2>/dev/null
  openssl req -x509 -new -nodes -key "$tmp/ca.key" -sha256 -days "$DAYS_CA" \
    -subj "/CN=airgap-k8s-bundle site CA/O=airgap-k8s-bundle" \
    -addext "basicConstraints=critical,CA:TRUE,pathlen:0" \
    -addext "keyUsage=critical,keyCertSign,cRLSign" \
    -out "$tmp/ca.crt" 2>/dev/null
  sudo install -m 600 "$tmp/ca.key" "$CA_DIR/ca.key"
  sudo install -m 644 "$tmp/ca.crt" "$CA_DIR/ca.crt"
  rm -rf "$tmp"
fi
sudo install -m 644 "$CA_DIR/ca.crt" "$ROOT/policies/ca.crt"
mkdir -p "$ROOT/certs"
sudo install -m 644 "$CA_DIR/ca.crt" "$ROOT/certs/ca.crt"

# leaf <name> <SAN list>
leaf() {
  local name="$1" sans="$2"
  if sudo test -f "$CA_DIR/$name.crt" && \
     sudo openssl x509 -in "$CA_DIR/$name.crt" -noout -checkend 2592000 >/dev/null 2>&1; then
    echo "==> cert $name: existing, valid >30d"
  else
    echo "==> issuing cert $name ($sans)"
    tmp="$(mktemp -d)"
    openssl genrsa -out "$tmp/$name.key" 2048 2>/dev/null
    openssl req -new -key "$tmp/$name.key" -subj "/CN=$name" -out "$tmp/$name.csr" 2>/dev/null
    printf 'subjectAltName=%s\nextendedKeyUsage=serverAuth\n' "$sans" > "$tmp/ext.cnf"
    # CA key never leaves root ownership: sign via sudo, output to tmp.
    sudo openssl x509 -req -in "$tmp/$name.csr" -CA "$CA_DIR/ca.crt" \
      -CAkey "$CA_DIR/ca.key" -CAcreateserial -sha256 -days "$DAYS_LEAF" \
      -extfile "$tmp/ext.cnf" \
      -out "$tmp/$name.crt" 2>/dev/null
    sudo install -m 600 "$tmp/$name.key" "$CA_DIR/$name.key"
    sudo install -m 644 "$tmp/$name.crt" "$CA_DIR/$name.crt"
    sudo rm -f "$CA_DIR/ca.srl"
    rm -rf "$tmp"
  fi
  # Public cert copy for verify.sh expiry checks (no key material).
  sudo install -m 644 "$CA_DIR/$name.crt" "$ROOT/certs/$name.crt"
}

leaf vault      "DNS:vault,DNS:vault.vault,DNS:vault.vault.svc,DNS:vault.vault.svc.cluster.local,DNS:localhost,IP:127.0.0.1"
leaf registry   "DNS:localhost,IP:127.0.0.1"
leaf argocd-server "DNS:argocd-server,DNS:argocd-server.argocd,DNS:argocd-server.argocd.svc,DNS:argocd-server.argocd.svc.cluster.local,DNS:localhost,IP:127.0.0.1"
leaf grafana    "DNS:grafana,DNS:grafana.monitoring,DNS:grafana.monitoring.svc,DNS:grafana.monitoring.svc.cluster.local,DNS:localhost,IP:127.0.0.1"
leaf prometheus "DNS:prometheus,DNS:prometheus.monitoring,DNS:prometheus.monitoring.svc,DNS:prometheus.monitoring.svc.cluster.local,DNS:localhost,IP:127.0.0.1"
leaf demo-app   "DNS:demo-app,DNS:demo-app.demo,DNS:demo-app.demo.svc,DNS:demo-app.demo.svc.cluster.local,DNS:localhost,IP:127.0.0.1"

echo "==> TLS certs ready; CA cert at policies/ca.crt (keys root-only in $CA_DIR)"
