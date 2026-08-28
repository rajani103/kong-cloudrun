"""
Tiny "expensive" API for the Kong-in-front-of-Cloud-Run demo.

One endpoint, GET /products, that sleeps ~300ms before answering — like a
slow DB query or downstream call would. That cost is what makes the demo
land: rate-limiting protects it from being hammered, and proxy-cache makes
repeat reads instant by skipping this sleep entirely.

Cloud Run injects the PORT env var and expects the container to listen on
it (falls back to 8080 for local runs where PORT isn't set).
"""
import os
import time

from flask import Flask, jsonify

app = Flask(__name__)

PRODUCTS = [
    {"id": 1, "name": "Kong Gateway", "price": 0},
    {"id": 2, "name": "Cloud Run", "price": 0},
    {"id": 3, "name": "Rate Limiting Plugin", "price": 0},
    {"id": 4, "name": "Proxy Cache Plugin", "price": 0},
]


@app.get("/products")
def products():
    time.sleep(0.3)  # simulate a slow backend (DB query, downstream call, etc.)
    return jsonify(PRODUCTS)


@app.get("/healthz")
def healthz():
    return jsonify({"status": "ok"})


if __name__ == "__main__":
    port = int(os.environ.get("PORT", 8080))
    app.run(host="0.0.0.0", port=port)
