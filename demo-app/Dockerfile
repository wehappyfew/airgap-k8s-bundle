FROM python:3.12-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY main.py .
EXPOSE 8000
# TLS when cert/key are mounted (install.sh creates demo-app-tls secret);
# plain HTTP only for local dev without certs.
CMD ["sh", "-c", "if [ -n \"$TLS_CERT_FILE\" ] && [ -f \"$TLS_CERT_FILE\" ]; then exec uvicorn main:app --host 0.0.0.0 --port 8000 --ssl-certfile \"$TLS_CERT_FILE\" --ssl-keyfile \"$TLS_KEY_FILE\"; else exec uvicorn main:app --host 0.0.0.0 --port 8000; fi"]
