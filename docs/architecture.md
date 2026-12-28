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
- **In-cluster TLS from a site-local CA, pre-generated certs**: Vault,
  registry, ArgoCD server, Grafana, Prometheus and the demo app all serve
  HTTPS with leaf certs issued by a CA generated on the node at install
  time (`scripts/gen-certs.sh`, openssl only). Pre-generated over
  cert-manager: no extra controller/RAM on an 8GB edge node, no ACME or
  external issuer to reach in an air gap, and the CA certificate (public)
  ships in the signed bundle (`policies/ca.crt`) so clients pin trust
  explicitly. CA/leaf keys are root-only on the node, never in git/bundle.
  Clients verify against the CA: containerd + docker (registry), Kyverno
  and cosign (`SSL_CERT_FILE`), demo app (Vault), Prometheus scrape,
  Grafana datasource. Remaining plaintext by design: the read-only
  `git://` GitOps transport on the node LAN (manifests only, no secrets;
  integrity from the signed bundle + digest pinning + admission policy)
  and ArgoCD's internal redis/repo-server gRPC on the pod network.

HA variant (documented, not v1): 3-node k3s with embedded etcd, Vault raft
3 replicas, registry replicated or shared storage.
