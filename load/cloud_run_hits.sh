#!/usr/bin/env bash
# cloud_run_hits.sh — count requests that ACTUALLY reached Cloud Run recently.
#
# This is the "protect the bill" number: Cloud Run bills per request/compute-second
# it actually serves. Kong's rate-limiting (429) and proxy-cache (Hit) both stop a
# request before it reaches Cloud Run, so this count stays tiny even when flood.sh
# just sent tens of thousands of requests at Kong.
#
# Usage: ./cloud_run_hits.sh [freshness]
#   ./load/cloud_run_hits.sh 2m      # requests to Cloud Run in the last 2 minutes
#   ./load/cloud_run_hits.sh         # defaults to 2m
#
# Run this right after a flood.sh beat to see how many of those requests actually
# cost Cloud Run compute.
set -euo pipefail

SERVICE="kong-demo-backend"
REGION="asia-east1"
PROJECT="kong-cloudrun-demo"
FRESHNESS="${1:-2m}"

command -v gcloud >/dev/null 2>&1 || { echo "gcloud not found" >&2; exit 1; }

COUNT=$(gcloud logging read \
  "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"$SERVICE\" AND httpRequest.requestMethod=\"GET\"" \
  --project="$PROJECT" \
  --freshness="$FRESHNESS" \
  --format="value(timestamp)" 2>/dev/null | grep -c . || true)

echo "Cloud Run ($SERVICE, $REGION) actually served: $COUNT request(s) in the last $FRESHNESS"
