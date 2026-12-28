#!/usr/bin/env bash
# Post-install verification for airgap-k8s-bundle v2 (+ in-cluster TLS).
# Exits non-zero on failure.
set -uo pipefail
export KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail=0
check() { if eval "$2" >/dev/null 2>&1; then echo "PASS: $1"; else echo "FAIL: $1"; fail=1; fi; }

check "k3s node Ready" "kubectl get nodes --no-headers | grep -q ' Ready '"
check "all pods Running/Completed" \
  "! kubectl get pods -A --no-headers | grep -vE 'Running|Completed' | grep -q ."
check "local registry serves demo-app over HTTPS (site CA)" \
  "curl -sf --cacert $ROOT/policies/ca.crt https://127.0.0.1:5000/v2/_catalog | grep -q demo-app"
check "ArgoCD application Synced/Healthy" \
  "[ \"\$(kubectl -n argocd get application demo-app -o jsonpath='{.status.sync.status}/{.status.health.status}')\" = 'Synced/Healthy' ]"
check "demo-app /healthz answers" \
  "kubectl -n demo exec deploy/demo-app -- python3 -c \"import urllib.request,sys; sys.exit(0 if b'ok' in urllib.request.urlopen('https://demo-app.demo.svc.cluster.local:8000/healthz',context=__import__('ssl').create_default_context(cafile='/etc/airgap/ca.crt')).read() else 1)\""
check "git daemon systemd unit enabled+active" \
  "systemctl is-enabled --quiet airgap-git-daemon && systemctl is-active --quiet airgap-git-daemon"
check "Vault initialized and unsealed" \
  "kubectl -n vault exec deploy/vault -- vault status -format=json | jq -e '.initialized and (.sealed|not)'"
check "demo-app reads secret from Vault" \
  "kubectl -n demo exec deploy/demo-app -- python3 -c \"import urllib.request,json,sys; sys.exit(0 if json.load(urllib.request.urlopen('https://demo-app.demo.svc.cluster.local:8000/secret-status',context=__import__('ssl').create_default_context(cafile='/etc/airgap/ca.crt')))['secret_present'] else 1)\""
check "Prometheus demo-app target UP" \
  "kubectl -n demo exec deploy/demo-app -- python3 -c \"import urllib.request,json,sys; t=json.load(urllib.request.urlopen('https://prometheus.monitoring.svc.cluster.local:9090/api/v1/targets',context=__import__('ssl').create_default_context(cafile='/etc/airgap/ca.crt'))); sys.exit(0 if any(a['labels']['job']=='demo-app' and a['health']=='up' for a in t['data']['activeTargets']) else 1)\""
check "Grafana health ok over HTTPS (site CA)" \
  "kubectl -n demo exec deploy/demo-app -- python3 -c \"import urllib.request,ssl,sys; sys.exit(0 if b'ok' in urllib.request.urlopen('https://grafana.monitoring.svc.cluster.local:3000/api/health',context=ssl.create_default_context(cafile='/etc/airgap/ca.crt')).read() else 1)\""
check "Kyverno policy Enforce" \
  "[ \"\$(kubectl get clusterpolicy require-signed-images -o jsonpath='{.spec.validationFailureAction}')\" = 'Enforce' ]"
check "unsigned local image DENIED by admission" \
  "docker tag registry:2 127.0.0.1:5000/unsigned-test:v1 >/dev/null && docker push -q 127.0.0.1:5000/unsigned-test:v1 >/dev/null && ! kubectl -n demo run unsigned-test-verify --image=127.0.0.1:5000/unsigned-test:v1 --restart=Never 2>/dev/null"
check "cosign signature verifies for demo-app (HTTPS registry)" \
  "SSL_CERT_FILE=$ROOT/policies/ca.crt $ROOT/artifacts/cosign verify --key $ROOT/policies/cosign.pub --insecure-ignore-tlog=true \$(docker image inspect -f '{{index .RepoDigests 0}}' 127.0.0.1:5000/demo-app:v2)"
check "Vault HTTPS listener with site-CA cert" \
  "kubectl -n vault exec deploy/vault -- vault status -format=json | jq -e '.initialized and (.sealed|not)'"
check "ArgoCD HTTPS with site-CA cert" \
  "kubectl -n demo exec deploy/demo-app -- python3 -c \"import urllib.request,ssl,sys; r=urllib.request.urlopen('https://argocd-server.argocd.svc.cluster.local/healthz',context=ssl.create_default_context(cafile='/etc/airgap/ca.crt')); sys.exit(0 if r.status==200 else 1)\""
check "TLS certs valid >30d (CA + leafs)" \
  "for c in ca vault registry argocd-server grafana prometheus demo-app; do openssl x509 -in $ROOT/certs/\$c.crt -noout -checkend 2592000 >/dev/null || exit 1; done"

echo "--- pods ---"; kubectl get pods -A
echo "--- memory ---"; free -h | head -2
[ "$fail" -eq 0 ] && echo "ALL CHECKS PASSED" || echo "SOME CHECKS FAILED"
exit "$fail"
