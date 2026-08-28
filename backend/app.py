"""
Tiny "expensive" API for the Kong-in-front-of-Cloud-Run demo.

One endpoint, GET /products, that sleeps ~300ms before answering — like a
slow DB query or downstream call would. That cost is what makes the demo
land: rate-limiting protects it from being hammered, and proxy-cache makes
repeat reads instant by skipping this sleep entirely.

Cloud Run injects the PORT env var and expects the container to listen on
it (falls back to 8080 for local runs where PORT isn't set).

/stats is a demo-only instrumentation endpoint: an in-memory counter of how
many times /products actually ran on this instance, so the talk can prove
"how many requests really reached the backend" with an instant, synchronous
read instead of waiting on Cloud Logging to catch up. Not meant for
production — there's no auth on /stats/reset, and the count is per-instance
(fine here since a single Cloud Run instance easily covers this demo's
load, but it wouldn't add up across instances if Cloud Run scaled out).
"""
import os
import threading
import time

from flask import Flask, jsonify

app = Flask(__name__)

PRODUCTS = [
    {"id": 1, "name": "Kong Gateway", "price": 0},
    {"id": 2, "name": "Cloud Run", "price": 0},
    {"id": 3, "name": "Rate Limiting Plugin", "price": 0},
    {"id": 4, "name": "Proxy Cache Plugin", "price": 0},
]

_hits_lock = threading.Lock()
_hits = 0


@app.get("/products")
def products():
    global _hits
    time.sleep(0.3)  # simulate a slow backend (DB query, downstream call, etc.)
    with _hits_lock:
        _hits += 1
    return jsonify(PRODUCTS)


@app.get("/healthz")
def healthz():
    return jsonify({"status": "ok"})


@app.get("/stats")
def stats():
    return jsonify({"hits": _hits})


@app.post("/stats/reset")
def stats_reset():
    global _hits
    with _hits_lock:
        _hits = 0
    return jsonify({"hits": _hits})


if __name__ == "__main__":
    port = int(os.environ.get("PORT", 8080))
    app.run(host="0.0.0.0", port=port)
