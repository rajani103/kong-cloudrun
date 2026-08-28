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

Cloud Run backend is already deployed and scale-to-zero — nothing to redeploy on stage. But do
this warm-up curl **before** Beat 1, off camera, and not just for compute:

```bash
curl -s -o /dev/null -w "%{http_code}\n" https://kong-demo-backend-usevkisumq-de.a.run.app/products
```

If the service has been idle, this first request eats a cold start (~1-2s) *and* the first
request after a cold start is also the one whose Cloud Run request log takes longest to become
queryable — sometimes past a minute. Doing this warm-up now means Beat 1's `cloud_run_hits.sh`
check behaves normally instead of confusingly showing near-zero right after a real flood.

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

**Observed**: 214 requests / 6s, 100% `200`.

Immediately after, show how many of those actually cost Cloud Run compute:

```bash
./load/cloud_run_hits.sh 2m
```

**Observed**: ~203 of 214 actually reached Cloud Run — essentially 1:1. Every request you send
is a request Cloud Run bills for. (Using a 2-minute window here, not 1 — log propagation right
after this beat can lag a little since it's the first real traffic of the take. If you did the
warm-up curl above, this should come back quickly and accurately.)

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

**Observed**: `200: 128` (two rate-limit windows fell inside this run — fixed-window
rate-limiting can grant a fresh allotment mid-flood, worth a one-line mention on camera),
`429: 84,512` in 8s.

Immediately after, check Cloud Run again — this is the payoff shot:

```bash
./load/cloud_run_hits.sh 20s
```

**Observed**: **~20** requests reached Cloud Run in the 20s window right after 84,640 requests
hit Kong — not literally zero, and that's worth saying out loud on camera: Kong's `proxy-cache`
doesn't lock or coalesce concurrent requests, so the very first wave of concurrent workers (here,
20 — matching the flood's concurrency setting) all race past the still-empty cache and hit
Cloud Run simultaneously before the first response comes back and populates it. Every request
after that first wave is a `Hit`. So the real number is **~20 out of 84,640 — a 0.03%
pass-through rate**, and it's an honest, explainable number rather than a suspiciously clean
zero.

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
[ 4s/ 8s]  200 OK: 128    | 429 Rate-Limited: 35783  | other: 0      | total: 35911
```

The 429 counter visibly racing away from the flat 200 line is the core visual. The
`cloud_run_hits.sh` output right after is the payoff — put both in the same frame if you can
(split terminal), or cut directly from one to the other.

## Fallback stills (screenshot these in advance)

1. The final `flood.sh` tally for Beat 1 (all `200`, no cap, no auth needed).
2. The `401` response for an unauthenticated request through Kong.
3. The final `flood.sh` tally for Beat 3 (`200` capped, `429` in the tens of thousands).
4. The `cloud_run_hits.sh` output showing ~20 Cloud Run hits (vs. 84,640 sent) right after Beat 3's flood.
5. The `curl -D -` output showing `X-Cache-Status: Miss` then `Hit` with `time_total` values.

If a re-take goes wrong, cut to these stills — the story is identical.

## Numbers for slides

| Metric | Value |
|---|---|
| Auth | `key-auth`, single demo consumer/key |
| Rate limit | 60 requests/minute (`policy: local`) |
| Cache TTL | 30s (`strategy: memory`) |
| Direct flood (no Kong) | 214 reqs / 6s, 100% `200`, ~203 actually reached Cloud Run |
| Unauthenticated request through Kong | `401`, rejected before rate-limiting/cache |
| Flood through Kong (authenticated) | `200: 128`, `429: 84,512` in 8s |
| Cloud Run hits right after that flood | **~20** in the following 20s (~0.03% pass-through — the first concurrent wave races the still-empty cache) |
| Cache Miss latency | ~0.68-0.78s (hits Cloud Run + 300ms sleep) |
| Cache Hit latency | ~0.006s (~100-130x faster) |

## Teardown after recording

```bash
gcloud run services delete kong-demo-backend --region=asia-east1 --project=kong-cloudrun-demo
docker compose -f gateway/docker-compose.yml down
```
