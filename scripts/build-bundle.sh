#!/usr/bin/env bash
# Build the signed offline bundle: repo + staged artifacts + image tarballs,
# packaged as dist/bundle.tar.zst with sha256 checksum and cosign signature.
# Verify on the customer site before installing:
#   sha256sum -c bundle.sha256
#   cosign verify-blob --key cosign.pub --signature bundle.tar.zst.sig bundle.tar.zst
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ART="$ROOT/artifacts"; DIST="$ROOT/dist"
COSIGN_KEY="${COSIGN_KEY:-/root/.airgap-cosign/cosign.key}"
mkdir -p "$ART/images" "$DIST"

# Export every runtime image as a tarball (offline import on the target).
IMAGES="registry:2 quay.io/argoproj/argocd:v3.6.7
  public.ecr.aws/docker/library/redis:8.10.1-alpine hashicorp/vault:1.19.0
  prom/prometheus:v3.2.1 grafana/grafana:11.5.2
  reg.kyverno.io/kyverno/kyverno:v1.14.2 reg.kyverno.io/kyverno/kyvernopre:v1.14.2
  127.0.0.1:5000/demo-app:v2"
for img in $IMAGES; do
  f="$ART/images/$(echo "$img" | tr '/:' '__').tar"
  if [ ! -s "$f" ]; then
    docker image inspect "$img" >/dev/null 2>&1 || docker pull -q "$img"
    echo "==> saving $img"
    docker save "$img" -o "$f"
  fi
done

echo "==> packaging bundle.tar.zst"
tar --exclude=.git --exclude=dist --exclude='*.sbom.spdx.json' \
  -I 'zstd -10 -T0' -cf "$DIST/bundle.tar.zst" -C "$(dirname "$ROOT")" "$(basename "$ROOT")"
# SBOM ships beside the bundle (also attested on the image in the registry).
cp "$ROOT/bundle/demo-app.sbom.spdx.json" "$DIST/" 2>/dev/null || true
cp "$ROOT/policies/cosign.pub" "$DIST/cosign.pub"
(cd "$DIST" && sha256sum bundle.tar.zst > bundle.sha256)
if sudo test -f "$COSIGN_KEY"; then
  sudo env COSIGN_PASSWORD="" "$ART/cosign" sign-blob --key "$COSIGN_KEY" \
    --tlog-upload=false --yes \
    --output-signature "$DIST/bundle.tar.zst.sig" "$DIST/bundle.tar.zst" >/dev/null
  sudo chown "$(id -u):$(id -g)" "$DIST/bundle.tar.zst.sig"
  "$ART/cosign" verify-blob --key "$DIST/cosign.pub" \
    --signature "$DIST/bundle.tar.zst.sig" --insecure-ignore-tlog=true \
    "$DIST/bundle.tar.zst" >/dev/null && echo "==> bundle signature verified"
else
  echo "WARN: no cosign key at $COSIGN_KEY — bundle unsigned" >&2
fi
(cd "$DIST" && sha256sum -c bundle.sha256)
ls -lh "$DIST"
