#!/usr/bin/env bash
# cloud_run_hits.sh — read the backend's own in-memory hit counter.
#
# This is the "protect the bill" number: Cloud Run bills per request/compute-second
# it actually serves. Kong's rate-limiting (429) and proxy-cache (Hit) both stop a
# request before it reaches Cloud Run, so this count stays tiny even when flood.sh
# just sent tens of thousands of requests at Kong.
#
# Reads GET /stats directly from Cloud Run (bypassing Kong on purpose — this is
# instrumentation on the backend itself, not part of the demo API surface). An
# earlier version of this script queried Cloud Logging instead, but log entries
# can take anywhere from seconds to several minutes to become queryable, which
# made it useless as a live, on-camera proof. A synchronous counter in the
# running instance has no such delay.
#
# Usage:
#   ./cloud_run_hits.sh reset   # zero the counter — run this before a beat
#   ./cloud_run_hits.sh         # read the current count — run this after a beat
set -euo pipefail

URL="https://kong-demo-backend-usevkisumq-de.a.run.app"
ACTION="${1:-read}"

command -v curl >/dev/null 2>&1 || { echo "curl not found" >&2; exit 1; }

if [ "$ACTION" = "reset" ]; then
    curl -s -X POST "$URL/stats/reset" | jq -r '"Counter reset — Cloud Run has served \(.hits) request(s) since."'
else
    curl -s "$URL/stats" | jq -r '"Cloud Run has actually served \(.hits) request(s) since the last reset (or deploy)."'
fi
