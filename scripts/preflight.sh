#!/usr/bin/env bash
# preflight.sh <host> — S0. Fails closed; nothing runs until this is clean.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export PATH="$(go env GOPATH 2>/dev/null)/bin:$PATH"
HOST="${1:?usage: preflight.sh <host>}"
FAIL=0
SCOPE="${SCOPE_FILE:-$ROOT/engagements/current/scope.yaml}"
[ -f "$SCOPE" ] || SCOPE="$ROOT/harness/scope.yaml"

chk() { if [ "$1" -eq 0 ]; then echo "  ok   $2"; else echo "  FAIL $2"; FAIL=1; fi; }

echo "== scope file"
[ -f "$SCOPE" ]; chk $? "engagement scope exists ($SCOPE)"

echo "== scope validity"
python3 "$ROOT/scripts/scope_check.py" --all >/dev/null 2>&1; chk $? "scope parses and has allow rules"

echo "== host in scope"
python3 "$ROOT/scripts/scope_check.py" --host "$HOST" >/dev/null 2>&1; chk $? "$HOST allowed"

echo "== passive sources (keyless first)"
if curl -s -m 12 -o /dev/null https://internetdb.shodan.io/8.8.8.8; then
  echo "  ok   internetdb.shodan.io (keyless Shodan)"
else echo "  warn internetdb unreachable"; fi
if curl -s -m 12 -o /dev/null "https://api.certspotter.com/v1/issuances?domain=example.com&include_subdomains=true&expand=dns_names"; then
  echo "  ok   certspotter (keyless CT)"
else echo "  warn certspotter unreachable (crt.sh fallback only)"; fi
for k in SHODAN_API_KEY CENSYS_ID VIRUSTOTAL_KEY; do
  [ -n "${!k:-}" ] && echo "  ok   $k set (bonus)" || true
done

echo "== toolchain"
for b in nmap httpx nuclei subfinder ffuf jq curl; do
  command -v "$b" >/dev/null 2>&1; chk $? "$b"
done

echo "== wrapper"
OUT="$("$ROOT/scripts/h.sh" "$HOST" preflight -- true 2>&1)" || true
printf '%s\n' "$OUT" | grep -q '== sha256:'; chk $? "h.sh writes hashed artifact"

echo "== oob"
if [ -x "$ROOT/scripts/oob.py" ] && command -v interactsh-client >/dev/null 2>&1; then
  python3 "$ROOT/scripts/oob.py" start "$HOST" >/dev/null 2>&1; chk $? "interactsh up"
else
  echo "  warn interactsh-client missing; blind classes will be missed"
fi

echo "== state"
if [ -f "$ROOT/state/$HOST.json" ]; then echo "  ok   state exists"; else
  python3 "$ROOT/scripts/state.py" init "$HOST" >/dev/null 2>&1; chk $? "state initialised"
fi

echo
[ "$FAIL" -eq 0 ] && echo "PREFLIGHT OK" || { echo "PREFLIGHT FAILED — fix above"; exit 1; }
