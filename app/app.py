"""Demo app: the last box of the diagram.

Every response reports what the app saw, so the end-to-end test can prove the
request crossed all hops and that the final hop (NGINX -> app) was TLS.
"""

import os
import socket

from flask import Flask, jsonify, request

app = Flask(__name__)


@app.get("/healthz")
def healthz():
    return {"status": "ok"}


@app.get("/")
def index():
    return jsonify(
        message="Hello from Flask in GKE (Project B), reached via PSC from Project A",
        pod=socket.gethostname(),
        namespace=os.environ.get("POD_NAMESPACE", "app"),
        # "https" means gunicorn terminated TLS on this hop (NGINX -> app).
        scheme=request.scheme,
        host=request.host,
        # Set by the load balancers / NGINX on the way in.
        x_forwarded_for=request.headers.get("X-Forwarded-For"),
        x_forwarded_proto=request.headers.get("X-Forwarded-Proto"),
        via=request.headers.get("Via"),
    )
