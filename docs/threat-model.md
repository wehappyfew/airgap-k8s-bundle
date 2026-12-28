# Threat model (summary)

Protects against: tampered bundle/images in transit (checksums + cosign),
unsigned or unvetted workloads reaching the cluster (Kyverno admission),
secrets in git/manifests (Vault), silent drift (ArgoCD reconciliation).

Does not protect against: compromised build machine or signing key, malicious
insider with Vault unseal shares, physical access to the node, kernel/runtime
exploits. Key rotation and revocation procedure: TODO before v1 release.
