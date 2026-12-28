# Threat model (summary)

Protects against: tampered bundle/images in transit (checksums + cosign),
unsigned or unvetted workloads reaching the cluster (Kyverno admission),
secrets in git/manifests (Vault), silent drift (ArgoCD reconciliation),
passive sniffing / MITM on the pod and node networks (in-cluster TLS from
a site-local CA on Vault, registry, ArgoCD, Grafana, Prometheus, demo app;
clients pin the CA, plaintext listeners are gone).

Does not protect against: compromised build machine or signing key, malicious
insider with Vault unseal shares, physical access to the node, kernel/runtime
exploits. Key rotation: generate a new cosign keypair, add the new public key to the
Kyverno policy alongside the old, re-sign images, then remove the old key.
Vault root token rotation and Shamir rekey are standard Vault operations.
TLS leaf rotation: delete the leaf pair in /root/.airgap-ca and re-run
install.sh (gen-certs re-issues, secrets re-apply, pods roll); CA rotation
is the same with the whole directory removed, plus redistributing the new
policies/ca.crt to any external clients.
Known limits (v2+TLS): Kyverno policy scopes to local-registry images
(127.0.0.1:5000/*) — upstream system images are digest-pinned in
bundle/images.txt but not signature-verified at admission; the read-only
git:// GitOps transport and ArgoCD internal redis/repo-server gRPC remain
plaintext on the node/pod network (manifests only, no secrets in either);
the site CA is a single root — compromise of /root/.airgap-ca/ca.key means
re-issuing every leaf (runbook rotation); single-node everything.
