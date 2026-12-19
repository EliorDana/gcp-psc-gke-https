"""Gunicorn serves the app over TLS (hop 4 of "HTTPS all the way")."""

import os

bind = f"0.0.0.0:{os.environ.get('PORT', '8443')}"
workers = int(os.environ.get("WEB_CONCURRENCY", "2"))
certfile = os.environ.get("TLS_CERT_FILE", "/tls/tls.crt")
keyfile = os.environ.get("TLS_KEY_FILE", "/tls/tls.key")
accesslog = "-"
errorlog = "-"
# Recycle workers periodically. New workers read the (possibly renewed) cert
# files mounted from the cert-manager Secret; `kubectl rollout restart` forces it.
max_requests = 10000
max_requests_jitter = 1000
