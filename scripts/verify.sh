#!/usr/bin/env bash
# Post-install verification for airgap-k8s-bundle v2. Exits non-zero on failure.
set -uo pipefail
export KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail=0
check() { if eval "$2" >/dev/null 2>&1; then echo "PASS: $1"; else echo "FAIL: $1"; fail=1; fi; }

check "k3s node Ready" "kubectl get nodes --no-headers | grep -q ' Ready '"
check "all pods Running/Completed" \
  "! kubectl get pods -A --no-headers | grep -vE 'Running|Completed' | grep -q ."
check "local registry serves demo-app" \
  "curl -sf http://127.0.0.1:5000/v2/_catalog | grep -q demo-app"
check "ArgoCD application Synced/Healthy" \
  "[ \"\$(kubectl -n argocd get application demo-app -o jsonpath='{.status.sync.status}/{.status.health.status}')\" = 'Synced/Healthy' ]"
check "demo-app /healthz answers" \
  "kubectl -n demo exec deploy/demo-app -- python3 -c \"import urllib.request,sys; sys.exit(0 if b'ok' in urllib.request.urlopen('http://127.0.0.1:8000/healthz').read() else 1)\""
check "git daemon systemd unit enabled+active" \
  "systemctl is-enabled --quiet airgap-git-daemon && systemctl is-active --quiet airgap-git-daemon"
check "Vault initialized and unsealed" \
  "kubectl -n vault exec deploy/vault -- vault status -format=json | jq -e '.initialized and (.sealed|not)'"
check "demo-app reads secret from Vault" \
  "kubectl -n demo exec deploy/demo-app -- python3 -c \"import urllib.request,json,sys; sys.exit(0 if json.load(urllib.request.urlopen('http://127.0.0.1:8000/secret-status'))['secret_present'] else 1)\""
check "Prometheus demo-app target UP" \
  "kubectl -n demo exec deploy/demo-app -- python3 -c \"import urllib.request,json,sys; t=json.load(urllib.request.urlopen('http://prometheus.monitoring.svc.cluster.local:9090/api/v1/targets')); sys.exit(0 if any(a['labels']['job']=='demo-app' and a['health']=='up' for a in t['data']['activeTargets']) else 1)\""
check "Grafana health ok" \
  "kubectl -n demo exec deploy/demo-app -- python3 -c \"import urllib.request,sys; sys.exit(0 if b'ok' in urllib.request.urlopen('http://grafana.monitoring.svc.cluster.local:3000/api/health').read() else 1)\""
check "Kyverno policy Enforce" \
  "[ \"\$(kubectl get clusterpolicy require-signed-images -o jsonpath='{.spec.validationFailureAction}')\" = 'Enforce' ]"
check "unsigned local image DENIED by admission" \
  "docker tag registry:2 127.0.0.1:5000/unsigned-test:v1 >/dev/null && docker push -q 127.0.0.1:5000/unsigned-test:v1 >/dev/null && ! kubectl -n demo run unsigned-test-verify --image=127.0.0.1:5000/unsigned-test:v1 --restart=Never 2>/dev/null"
check "cosign signature verifies for demo-app" \
  "$ROOT/artifacts/cosign verify --key $ROOT/policies/cosign.pub --allow-insecure-registry --insecure-ignore-tlog=true \$(docker image inspect -f '{{index .RepoDigests 0}}' 127.0.0.1:5000/demo-app:v2)"

echo "--- pods ---"; kubectl get pods -A
echo "--- memory ---"; free -h | head -2
[ "$fail" -eq 0 ] && echo "ALL CHECKS PASSED" || echo "SOME CHECKS FAILED"
exit "$fail"
