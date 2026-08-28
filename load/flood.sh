#!/usr/bin/env bash
# flood.sh — hit a URL with load via `hey`, printing a live 200-vs-429 tally.
#
# Usage: ./flood.sh <url> [total_seconds] [concurrency] [apikey]
#   ./load/flood.sh http://localhost:8888/products                                  # flood backend directly, no auth needed
#   ./load/flood.sh http://localhost:8000/products 15 50 <key>   # flood through Kong (needs a valid key-auth key)
#
# Defaults: 15s total, 50 concurrent workers — enough to visibly strain
# the 300ms backend and trip the 60/min rate limit within a few seconds.
# The 4th arg is optional: pass the demo apikey (see gateway/kong.yml) when
# flooding through Kong, since key-auth now rejects unauthenticated requests
# with 401 before rate-limiting or caching ever run.
#
# Why this loops `hey` in 1s bursts instead of one long run: `hey -o csv`
# buffers ALL results in memory and only writes them out once the whole run
# finishes, so a single long run gives no visible progress until the end.
# Running it in back-to-back 1-second bursts and accumulating the tally
# between them keeps `hey` as the actual load generator while still giving
# a number that visibly moves on screen — the whole point on stage.
set -euo pipefail

URL="${1:?Usage: flood.sh <url> [total_seconds] [concurrency] [apikey]}"
TOTAL="${2:-15}"
CONCURRENCY="${3:-50}"
APIKEY="${4:-}"

command -v hey >/dev/null 2>&1 || { echo "hey not found — install with: brew install hey" >&2; exit 1; }

HEY_HEADER_ARGS=()
if [ -n "$APIKEY" ]; then
    HEY_HEADER_ARGS=(-H "apikey: $APIKEY")
fi

echo "Flooding:    $URL"
echo "Duration:    ${TOTAL}s"
echo "Concurrency: $CONCURRENCY"
[ -n "$APIKEY" ] && echo "Auth:        apikey header set"
echo

CUM_OK=0
CUM_LIMITED=0
CUM_OTHER=0
CUM_TOTAL=0
ELAPSED=0
CSV_FILE="$(mktemp)"
trap 'rm -f "$CSV_FILE"' EXIT

while [ "$ELAPSED" -lt "$TOTAL" ]; do
    # status-code is CSV column 7:
    # response-time,DNS+dialup,DNS-lookup,request-write,response-delay,response-read,status-code,offset
    hey -z 1s -c "$CONCURRENCY" ${HEY_HEADER_ARGS[@]+"${HEY_HEADER_ARGS[@]}"} -o csv "$URL" > "$CSV_FILE" 2>/dev/null || true

    N=$(tail -n +2 "$CSV_FILE" | grep -c . || true)
    OK=$(tail -n +2 "$CSV_FILE" | awk -F',' '$7==200' | grep -c . || true)
    LIMITED=$(tail -n +2 "$CSV_FILE" | awk -F',' '$7==429' | grep -c . || true)
    OTHER=$((N - OK - LIMITED))

    CUM_OK=$((CUM_OK + OK))
    CUM_LIMITED=$((CUM_LIMITED + LIMITED))
    CUM_OTHER=$((CUM_OTHER + OTHER))
    CUM_TOTAL=$((CUM_TOTAL + N))
    ELAPSED=$((ELAPSED + 1))

    printf "\r\033[K  [%2ss/%2ss]  \033[1;32m200 OK: %-6s\033[0m | \033[1;31m429 Rate-Limited: %-6s\033[0m | other: %-6s | total: %-6s" \
        "$ELAPSED" "$TOTAL" "$CUM_OK" "$CUM_LIMITED" "$CUM_OTHER" "$CUM_TOTAL"
done

echo
echo
echo "================================================"
printf "  FINAL TALLY — 200: %-6s   429: %-6s   other: %-6s\n" "$CUM_OK" "$CUM_LIMITED" "$CUM_OTHER"
echo "================================================"
