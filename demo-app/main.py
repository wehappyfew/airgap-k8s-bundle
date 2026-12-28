import os, ssl, time, urllib.request, json
from fastapi import FastAPI, Request
from fastapi.responses import PlainTextResponse

app = FastAPI(title="airgap-demo-app")
START = time.time()
REQUESTS = {"total": 0}
VAULT_ADDR = os.environ.get("VAULT_ADDR", "https://vault.vault.svc.cluster.local:8200")
VAULT_CACERT = os.environ.get("VAULT_CACERT", "")
# Pin the site CA for Vault TLS; no plaintext fallback.
VAULT_CTX = ssl.create_default_context(cafile=VAULT_CACERT) if VAULT_CACERT else None
_secret_present = False

@app.middleware("http")
async def count(request: Request, call_next):
    REQUESTS["total"] += 1
    return await call_next(request)

@app.get("/healthz")
def healthz():
    return {"status": "ok", "version": "v2"}

def fetch_vault_secret():
    """K8s-auth login to Vault, read KV secret. Returns True if present.
    The secret value itself is never exposed by this app."""
    global _secret_present
    if _secret_present:
        return True
    try:
        sa = open("/var/run/secrets/kubernetes.io/serviceaccount/token").read()
        req = urllib.request.Request(
            f"{VAULT_ADDR}/v1/auth/kubernetes/login",
            data=json.dumps({"role": "demo", "jwt": sa}).encode(),
            headers={"Content-Type": "application/json"})
        token = json.load(urllib.request.urlopen(req, timeout=3, context=VAULT_CTX))["auth"]["client_token"]
        req = urllib.request.Request(f"{VAULT_ADDR}/v1/secret/data/demo",
                                     headers={"X-Vault-Token": token})
        data = json.load(urllib.request.urlopen(req, timeout=3, context=VAULT_CTX))
        _secret_present = bool(data["data"]["data"].get("message"))
    except Exception:
        _secret_present = False
    return _secret_present

@app.get("/secret-status")
def secret_status():
    return {"secret_present": fetch_vault_secret(), "source": "vault"}

@app.get("/metrics", response_class=PlainTextResponse)
def metrics():
    up = int(time.time() - START)
    return (f"# HELP demo_requests_total Total HTTP requests\n"
            f"# TYPE demo_requests_total counter\n"
            f"demo_requests_total {REQUESTS['total']}\n"
            f"# HELP demo_uptime_seconds Process uptime\n"
            f"# TYPE demo_uptime_seconds gauge\n"
            f"demo_uptime_seconds {up}\n"
            f"# HELP demo_secret_present Vault secret readable (1=yes)\n"
            f"# TYPE demo_secret_present gauge\n"
            f"demo_secret_present {1 if fetch_vault_secret() else 0}\n")
