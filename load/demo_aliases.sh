#!/usr/bin/env bash
# demo_aliases.sh — short, on-camera-friendly names for every run card command.
#
# Source this once per terminal, off camera, before recording:
#   source load/demo_aliases.sh
#
# Then on camera you only ever type the short name (e.g. `beat1`), never a
# long URL or curl one-liner — no copy-paste, no window-switching, no risk
# of a typo mid-take. Run from the project root (~/Desktop/kong-cloudrun).

CR_URL="https://kong-demo-backend-usevkisumq-de.a.run.app"
APIKEY="b5257e80b01073487a1f6881d84bdc8b"

warmup() {
    curl -s -o /dev/null -w "%{http_code}\n" "$CR_URL/products"
}

statsreset() {
    ./load/cloud_run_hits.sh reset
}

statscheck() {
    ./load/cloud_run_hits.sh
}

coldstart() {
    docker compose -f gateway/docker-compose.yml up -d --build
    docker compose -f gateway/docker-compose.yml ps
}

beat1() {
    ./load/flood.sh "$CR_URL/products" 6 20
}

beat2() {
    curl -s -o /dev/null -w "%{http_code}\n" http://localhost:8000/products
}

beat3() {
    ./load/flood.sh http://localhost:8000/products 8 20 "$APIKEY"
}

cachecheck() {
    curl -sD - -o /dev/null -H "apikey: $APIKEY" \
        http://localhost:8000/products -w "time=%{time_total}s\n" \
        | grep -iE "X-Cache-Status|time="
}

teardown() {
    gcloud run services delete kong-demo-backend --region=asia-east1 --project=kong-cloudrun-demo
    docker compose -f gateway/docker-compose.yml down
}

echo "Demo aliases loaded: warmup, statsreset, statscheck, coldstart, beat1, beat2, beat3, cachecheck, teardown"
