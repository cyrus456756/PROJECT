#!/usr/bin/env bash
# space.sh — reclaim disk. Safe: caches and transient only, never engagement data.
set -uo pipefail
echo "before: $(df -h / | tail -1 | awk '{print $4" free"}')"
go clean -cache 2>/dev/null || true
python3 -m pip cache purge >/dev/null 2>&1 || true
sudo -n apt-get clean 2>/dev/null || true
rm -rf "${GOCACHE:-/tmp/opencode/gocache}" /tmp/opencode/bootstrap-*.log 2>/dev/null
# module cache is only needed while building; drop it if root is nearly full
AVAIL=$(df --output=avail -m / | tail -1 | tr -d ' ')
if [ "$AVAIL" -lt 2048 ]; then go clean -modcache 2>/dev/null || true; fi
echo "after:  $(df -h / | tail -1 | awk '{print $4" free"}')"
du -sh "$(go env GOMODCACHE)" 2>/dev/null | sed 's/^/modcache /'
