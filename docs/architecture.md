# Architecture decisions

- **k3s over kubeadm/k0s**: single binary, offline tarball install, embedded
  datastore; right-sized for edge/customer-site single node.
- **zot registry**: OCI-native, arm64, can serve as pull-through mirror and
  store cosign signatures/SBOM attestations as OCI artifacts.
- **ArgoCD from local git**: bundle ships a bare repo; no external git,
  no credentials leaving the site.
- **Vault raft + Shamir**: no cloud KMS in an air gap; unseal shares are an
  operational procedure, documented in the runbook.
- **Kyverno over Gatekeeper**: YAML policies, cosign verification built in.
- **Pinned digests everywhere**: bundle/images.txt pins by digest, not tag.

HA variant (documented, not v1): 3-node k3s with embedded etcd, Vault raft
3 replicas, registry replicated or shared storage.
