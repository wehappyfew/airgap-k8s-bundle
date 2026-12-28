# Threat model (summary)

Protects against: tampered bundle/images in transit (checksums + cosign),
unsigned or unvetted workloads reaching the cluster (Kyverno admission),
secrets in git/manifests (Vault), silent drift (ArgoCD reconciliation).

Does not protect against: compromised build machine or signing key, malicious
insider with Vault unseal shares, physical access to the node, kernel/runtime
exploits. Key rotation: generate a new cosign keypair, add the new public key to the
Kyverno policy alongside the old, re-sign images, then remove the old key.
Vault root token rotation and Shamir rekey are standard Vault operations.
Known limits (v2): Kyverno policy scopes to local-registry images
(127.0.0.1:5000/*) — upstream system images are digest-pinned in
bundle/images.txt but not signature-verified at admission; Vault listener is
plain HTTP inside the cluster (TLS termination is a site decision); Grafana
demo password must be changed at hand-over; single-node everything.
