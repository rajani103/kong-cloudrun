# Kong in front of Cloud Run

A tiny demo for "Protect the Backend and the Bill: Kong in front of Cloud Run."

A slow `/products` API runs on Cloud Run (the one real, billable GCP resource in this repo).
Kong Gateway (open source, DB-less, in Docker) sits in front of it with three OSS plugins:

- **`key-auth`** — rejects unauthenticated requests with `401` before rate-limiting or caching
  ever run. "Protect the backend" as access control, not just load shedding.
- **`rate-limiting`** — 60 requests/minute, `local` policy. Past the limit, Kong returns `429`
  before the request ever reaches Cloud Run.
- **`proxy-cache`** — 30s TTL, in-memory. Repeat `GET /products` are served straight from Kong,
  skipping the backend's 300ms sleep entirely (`X-Cache-Status: Hit`).

The demo: flood the backend directly (it strains, no protection at all), then flood it through
Kong (auth + rate-limiting + caching), then prove the "bill" story by counting how few requests
actually reach Cloud Run once Kong is in front — see `DEMO.md`.

## Repo layout

```
backend/    Flask API, GET /products (300ms sleep), Dockerfile listens on $PORT
gateway/    Kong OSS DB-less: docker-compose.yml + kong.yml (service, route, plugins, consumer)
load/       flood.sh (hey-driven load, live 200-vs-429 tally)
            cloud_run_hits.sh (reads the backend's own hit counter — reset/read)
```

## Run it locally

```bash
cd gateway
docker compose up -d --build
```

- Backend (direct, bypassing Kong — no auth needed): `http://localhost:8888/products`
- Kong proxy (needs the demo apikey below): `http://localhost:8000/products`
- Kong admin API: `http://localhost:8001`

The demo apikey is declared in `gateway/kong.yml` as a throwaway consumer credential — not a
real secret, safe to commit and safe to say out loud:

```
APIKEY=b5257e80b01073487a1f6881d84bdc8b
```

Verify auth, caching, and rate limiting:

```bash
curl -s -o /dev/null -w "%{http_code}\n" http://localhost:8000/products                        # no key -> 401
curl -sD - -o /dev/null -H "apikey: $APIKEY" http://localhost:8000/products    # 1st: X-Cache-Status: Miss
curl -sD - -o /dev/null -H "apikey: $APIKEY" http://localhost:8000/products    # 2nd: X-Cache-Status: Hit
```

Flood it and watch the tally move:

```bash
../load/flood.sh http://localhost:8888/products 8 30                 # direct — no auth, no limit, all 200s
../load/flood.sh http://localhost:8000/products 8 30 $APIKEY   # through Kong — 200s cap, 429s pile up
```

Then check how many of those actually cost Cloud Run compute — the backend exposes `GET /stats`
and `POST /stats/reset`, an in-memory counter read instantly, no log-propagation delay:

```bash
../load/cloud_run_hits.sh reset   # zero the counter before a beat
../load/cloud_run_hits.sh         # read it after — direct flood: ~1:1, Kong flood: a handful
```

That handful after the Kong flood isn't exactly zero: Kong's `proxy-cache` doesn't lock
concurrent requests, so the first wave of concurrent workers (roughly your flood's `-c`
concurrency) races the still-empty cache before it's populated. Everything after that is a
cache `Hit`.

## Cloud Run deployment (the one billable resource)

Deployed with scale-to-zero and small limits so idle cost is $0 and load-test traffic stays
inside the free tier:

```bash
gcloud run deploy kong-demo-backend \
  --source=./backend \
  --region=asia-east1 \
  --platform=managed \
  --allow-unauthenticated \
  --min-instances=0 \
  --max-instances=3 \
  --memory=256Mi \
  --cpu=1 \
  --port=8080 \
  --project=kong-cloudrun-demo
```

Deployed service: `https://kong-demo-backend-usevkisumq-de.a.run.app`

After deploying, point `gateway/kong.yml`'s `services[0].url` at your own service URL, then:

```bash
cd gateway && docker compose restart kong
```

**Set a budget alert** before running any load tests (see `gcloud billing budgets create` in
`DEMO.md` for the exact command used for this project — ₹500/month with 50/90/100% thresholds).

**Teardown** — delete the Cloud Run service after the talk so nothing keeps running:

```bash
gcloud run services delete kong-demo-backend --region=asia-east1 --project=kong-cloudrun-demo
```

(Optional full cleanup — delete the whole demo project instead of just the service:
`gcloud projects delete kong-cloudrun-demo`)

## Plugin config (gateway/kong.yml)

```yaml
- name: key-auth
  config:
    key_names: [apikey]

- name: rate-limiting
  config:
    minute: 60
    policy: local
    fault_tolerant: true
    hide_client_headers: false

- name: proxy-cache
  config:
    response_code: [200]
    request_method: [GET]
    content_type: [application/json]
    cache_ttl: 30
    strategy: memory
```

Kong runs plugins in a fixed priority order regardless of declaration order: `key-auth` always
runs before `rate-limiting`, which always runs before `proxy-cache`.

Only OSS plugins bundled with Kong (`key-auth`, `rate-limiting`, `proxy-cache`) are used — no
Enterprise or `-advanced` plugins.
