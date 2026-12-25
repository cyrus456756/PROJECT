#!/usr/bin/env bash
# h.sh — mandatory command wrapper.
# UTC stamp, source IP, jitter, tee to artifacts, exit code, sha256 of output.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# projectdiscovery binaries take precedence over pip shims of the same name (httpx)
export PATH="$(go env GOPATH 2>/dev/null)/bin:${CARGO_HOME:-$HOME/.cargo}/bin:$PATH"
HOST="${1:?usage: h.sh <host> <tier> -- <cmd...>}"
TIER="${2:?tier}"
shift 2
[ "${1:-}" = "--" ] && shift

[ $# -gt 0 ] || { echo "h.sh: no command" >&2; exit 2; }

TS="$(date -u +%Y%m%dT%H%M%SZ)"
DIR="$ROOT/artifacts/$HOST"
LOG="$DIR/$TS-$TIER-$(basename "${1// /_}").log"
mkdir -p "$DIR"

# scope guard for the host
python3 "$ROOT/scripts/scope_check.py" --host "$HOST" >/dev/null || {
  echo "h.sh: $HOST out of scope" >&2; exit 3; }

# jitter (default 0.35 of a 0-4s base, from opsec.yaml)
JITTER_PCT="$(python3 - "$ROOT/harness/opsec.yaml" <<'PY' 2>/dev/null || echo 0.35
import re,sys
t=open(sys.argv[1]).read(); m=re.search(r'^jitter:\s*([0-9.]+)',t,re.M); print(m.group(1) if m else 0.35)
PY
)"
python3 -c "import random,time; time.sleep(random.uniform(0,4)*$JITTER_PCT)"

SRC="$(curl -s -m 4 --max-time 4 https://api.ipify.org 2>/dev/null || echo unknown)"

{
  echo "== $TS tier=$TIER host=$HOST"
  echo "== src=$SRC shell=$(id -un)@$(hostname)"
  echo "== cmd: $*"
} | tee "$LOG"

"$@" 2>&1 | tee -a "$LOG"
RC="${PIPESTATUS[0]}"

{
  echo "== rc=$RC"
  echo "== sha256: $(sha256sum "$LOG" | cut -d' ' -f1)"
} | tee -a "$LOG"

exit "$RC"
