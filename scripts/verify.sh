#!/usr/bin/env bash
# Post-install verification for airgap-k8s-bundle v1. Exits non-zero on failure.
set -euo pipefail
export KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
fail=0
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fail=1; fi; }

check "k3s node Ready" \
  "kubectl get nodes --no-headers | grep -q ' Ready '"
check "all pods Running/Completed" \
  "! kubectl get pods -A --no-headers | grep -vE 'Running|Completed' | grep -q ."
check "local registry serves demo-app" \
  "curl -sf http://127.0.0.1:5000/v2/_catalog | grep -q demo-app"
check "ArgoCD application Synced/Healthy" \
  "[ \"\$(kubectl -n argocd get application demo-app -o jsonpath='{.status.sync.status}/{.status.health.status}')\" = 'Synced/Healthy' ]"
check "demo-app /healthz answers" \
  "kubectl -n demo exec deploy/demo-app -- python3 -c \"import urllib.request,sys; sys.exit(0 if b'ok' in urllib.request.urlopen('http://127.0.0.1:8000/healthz').read() else 1)\""

echo "--- pods ---"; kubectl get pods -A
echo "--- memory ---"; free -h | head -2
[ "$fail" -eq 0 ] && echo "ALL CHECKS PASSED" || echo "SOME CHECKS FAILED"
exit "$fail"
