from fastapi import FastAPI

app = FastAPI(title="airgap-demo-app")


@app.get("/healthz")
def healthz():
    return {"status": "ok"}


@app.get("/metrics")
def metrics():
    return {"service": "airgap-demo-app", "version": "v1"}
