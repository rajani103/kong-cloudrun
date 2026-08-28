# DEMO.md — recording runbook

Talk: "Protect the Backend and the Bill: Kong in front of Cloud Run"

This is being recorded, not run live — segments can be re-taken, so this runbook is a little
richer than a strict "can't fail on stage" cut would be. Still keep each clip short and clean.

## Cold start (under 2 minutes)

```bash
docker compose -f gateway/docker-compose.yml up -d --build      # backend + Kong, ~30-40s
docker compose -f gateway/docker-compose.yml ps                 # confirm both containers healthy
curl -s -H "apikey: b5257e80b01073487a1f6881d84bdc8b" http://localhost:8000/products | jq .
```

Cloud Run backend is already deployed and scale-to-zero — nothing to redeploy on stage. Do this
warm-up curl **before** Beat 1, off camera, just to eat the cold start (~1-2s) so it doesn't
land mid-flood:

```bash
curl -s -o /dev/null -w "%{http_code}\n" https://kong-demo-backend-usevkisumq-de.a.run.app/products
```

The backend also exposes `GET /stats` and `POST /stats/reset` — an in-memory counter of how many
times `/products` has actually run since the last reset or deploy. `./load/cloud_run_hits.sh`
reads it directly instead of querying Cloud Logging (which can take anywhere from seconds to
several minutes to catch up — useless for a live, on-camera number). Reset it once now:

```bash
./load/cloud_run_hits.sh reset
```

The demo apikey below is a throwaway credential for this local Kong instance (declared in
`gateway/kong.yml`), not a real secret — safe to say out loud on camera.

```
APIKEY=b5257e80b01073487a1f6881d84bdc8b
```

## Beat 1 — flood the backend directly (it strains, no protection at all)

```bash
./load/flood.sh https://kong-demo-backend-usevkisumq-de.a.run.app/products 6 20
```

**What to say**: no protection in front of this. Every request hits the 300ms-sleep backend
directly — no auth check, no rate limit. Watch the count climb with no cap.

**Observed**: 213 requests / 6s, 100% `200`.

Immediately after, show how many of those actually cost Cloud Run compute:

```bash
./load/cloud_run_hits.sh
```

**Observed**: **213 of 213** — exact match, read instantly straight from the running instance.
Every request you send is a request Cloud Run bills for.

Reset before the next beat:

```bash
./load/cloud_run_hits.sh reset
```

## Beat 2 — an unauthenticated request through Kong (protect the backend, security angle)

```bash
curl -s -o /dev/null -w "status=%{http_code}\n" http://localhost:8000/products
```

**What to say**: same route, but now behind Kong with the `key-auth` plugin. No key, no entry —
`401`, rejected before rate-limiting or caching even run. This is "protect the backend" as an
access-control story, not just a load story.

**Observed**: `401`.

## Beat 3 — flood through Kong with a valid key (rate-limiting throttles)

```bash
./load/flood.sh http://localhost:8000/products 8 20 $APIKEY
```

**What to say**: same flood as Beat 1, same backend, but authenticated and routed through Kong.
Watch `200` cap out, and `429` take over immediately after — Kong rejects the excess *before*
it ever reaches Cloud Run. Point at the number that moves: **the 429 counter racing into the
tens of thousands while 200 stays flat.**

**Observed**: `200: 64`, `429: 78,938`, total 79,002 in 8s.

Immediately after, check Cloud Run again — this is the payoff shot:

```bash
./load/cloud_run_hits.sh
```

**Observed**: **20** — out of 79,002 requests sent to Kong, exactly 20 actually reached Cloud
Run. Not zero, and that's worth saying out loud on camera: Kong's `proxy-cache` doesn't lock or
coalesce concurrent requests, so the very first wave of concurrent workers (here, 20 — matching
the flood's `-c 20` concurrency) all race past the still-empty cache and hit Cloud Run
simultaneously before the first response comes back and populates it. Every request after that
first wave is a `Hit`. **20 out of 79,002 — a 0.025% pass-through rate** — an honest, explainable
number rather than a suspiciously clean zero.

## Beat 4 — repeat GETs through Kong (cache hits are instant)

```bash
curl -sD - -o /dev/null -H "apikey: $APIKEY" http://localhost:8000/products -w "time=%{time_total}s\n" | grep -iE "X-Cache-Status|time="
curl -sD - -o /dev/null -H "apikey: $APIKEY" http://localhost:8000/products -w "time=%{time_total}s\n" | grep -iE "X-Cache-Status|time="
```

**What to say**: first request is a `Miss` — it actually goes to Cloud Run, 300ms sleep and all.
Second request is a `Hit` — served straight out of Kong's memory, no trip to Cloud Run at all.

**Observed**: Miss ~0.68-0.78s → Hit ~0.006s (about 100-130x faster, zero backend load).

## The number to keep on screen

Run `flood.sh` in a terminal with a large font — it redraws a single line every second:

```
[ 4s/ 8s]  200 OK: 64     | 429 Rate-Limited: 33690  | other: 0      | total: 33754
```

The 429 counter visibly racing away from the flat 200 line is the core visual. The
`cloud_run_hits.sh` output right after is the payoff — put both in the same frame if you can
(split terminal), or cut directly from one to the other.

## Fallback stills (screenshot these in advance)

1. The final `flood.sh` tally for Beat 1 (all `200`, no cap, no auth needed).
2. The `401` response for an unauthenticated request through Kong.
3. The final `flood.sh` tally for Beat 3 (`200` capped, `429` in the tens of thousands).
4. The `cloud_run_hits.sh` output showing 20 Cloud Run hits (vs. 79,002 sent) right after Beat 3's flood.
5. The `curl -D -` output showing `X-Cache-Status: Miss` then `Hit` with `time_total` values.

If a re-take goes wrong, cut to these stills — the story is identical.

## Numbers for slides

| Metric | Value |
|---|---|
| Auth | `key-auth`, single demo consumer/key |
| Rate limit | 60 requests/minute (`policy: local`) |
| Cache TTL | 30s (`strategy: memory`) |
| Direct flood (no Kong) | 213 reqs / 6s, 100% `200`, **213 of 213** reached Cloud Run |
| Unauthenticated request through Kong | `401`, rejected before rate-limiting/cache |
| Flood through Kong (authenticated) | `200: 64`, `429: 78,938` in 8s (79,002 total) |
| Cloud Run hits right after that flood | **20** (~0.025% pass-through — the first concurrent wave races the still-empty cache) |
| Cache Miss latency | ~0.68-0.78s (hits Cloud Run + 300ms sleep) |
| Cache Hit latency | ~0.006s (~100-130x faster) |

## Teardown after recording

```bash
gcloud run services delete kong-demo-backend --region=asia-east1 --project=kong-cloudrun-demo
docker compose -f gateway/docker-compose.yml down
```
