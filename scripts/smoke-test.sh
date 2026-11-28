#!/usr/bin/env bash
# End-to-end smoke test: create a link, follow it, verify the worker counted the click.
# Usage: scripts/smoke-test.sh [BASE_URL]
set -euo pipefail

BASE_URL="${1:-${BASE_URL:-http://localhost:8000}}"
TIMEOUT="${TIMEOUT:-60}"

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
fail() { printf '\033[1;31mFAIL:\033[0m %s\n' "$*" >&2; exit 1; }

log "waiting for $BASE_URL/readyz"
for ((i = 0; i < TIMEOUT; i++)); do
  curl -fsS "$BASE_URL/readyz" >/dev/null 2>&1 && break
  sleep 1
done
curl -fsS "$BASE_URL/readyz" >/dev/null || fail "API not ready after ${TIMEOUT}s"

target="https://example.com/smoke-$RANDOM"
log "creating short link for $target"
resp=$(curl -fsS -X POST "$BASE_URL/api/links" -H 'Content-Type: application/json' -d "{\"url\":\"$target\"}")
code=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["code"])' <<<"$resp")
[[ -n "$code" ]] || fail "no code in response: $resp"

log "following /$code three times"
for _ in 1 2 3; do
  location=$(curl -fsS -o /dev/null -w '%{redirect_url}' "$BASE_URL/$code")
  [[ "$location" == "$target" ]] || fail "redirected to '$location', expected '$target'"
done

log "waiting for worker to aggregate clicks"
for ((i = 0; i < 30; i++)); do
  clicks=$(curl -fsS "$BASE_URL/api/links/$code" | python3 -c 'import json,sys; print(json.load(sys.stdin)["clicks"])')
  [[ "$clicks" -ge 3 ]] && { log "OK: $clicks clicks recorded for /$code"; exit 0; }
  sleep 1
done
fail "expected 3 clicks, got $clicks"
