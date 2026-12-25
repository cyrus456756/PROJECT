#!/usr/bin/env bash
# notify.sh "<message>" — push to ntfy/webhook/Slack. Silent no-op without NOTIFY_URL.
set -uo pipefail
MSG="${1:?usage: notify.sh <message>}"
URL="${NOTIFY_URL:-}"
[ -n "$URL" ] || exit 0
HOST="${SCOPE_HOST:-harness}"
curl -s -m 10 -X POST "$URL" \
  -H "Title: $HOST" -H "Tags: skull" \
  --data-binary "$MSG" >/dev/null 2>&1 || true
