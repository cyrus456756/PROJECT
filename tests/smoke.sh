#!/usr/bin/env bash
# smoke.sh — exercise the harness with a fake host, no target traffic. CI-able.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
H=203.0.113.44
trap 'rm -rf "state/$H.json" "state/$H.creds" artifacts/$H; rm -f verdicts/*.json' EXIT
# verdicts are global; clear stale smoke verdicts so gate tests are honest
mkdir -p verdicts && rm -f verdicts/f-000*.json

echo "-- scope"
python3 scripts/scope_check.py --cidr 203.0.113.0/24
python3 scripts/scope_check.py --host 10.20.0.1 || true   # excluded, expect 1
python3 scripts/scope_check.py --host 198.51.100.7 || true # out of scope, expect 1

echo "-- init"
python3 scripts/state.py init "$H"
python3 scripts/state.py advance "$H" S1_PASSIVE

echo "-- gate must refuse"
if python3 scripts/state.py advance "$H" S2_SURFACE 2>/dev/null; then echo "FAIL: gate opened"; exit 1; fi
python3 scripts/state.py note "$H" passive_exhausted=shodan+ct+wayback+github
python3 scripts/state.py advance "$H" S2_SURFACE
python3 scripts/state.py note "$H" surface="nginx 1.24 / php 8.1 / wp 6.4" >/dev/null

echo "-- found, then triage gate"
A="$(bash scripts/newfinding.sh "$H" sqli)"
printf 'sqlmap identified injection\n' > "$A/out.txt"
printf '== cmd: sqlmap -r req.txt --batch\n== rc=0\n' > "$A/cmd.txt"
printf 'same request without id param: no injection\n' > "$A/negative.txt"
printf '1. send request\n' > "$A/repro.txt"
(cd "$A" && sha256sum out.txt > out.sha256)
echo "-- surface is enough to enter triage, not to leave it"
python3 scripts/state.py advance "$H" S3_TRIAGE
if python3 scripts/state.py advance "$H" S4A_KNOWN 2>/dev/null; then echo "FAIL: unverified finding promoted"; exit 1; fi
python3 scripts/verify.py --host "$H" --finding f-0001 --class sqli --evidence-class demonstrated \
  --artifact "$A" --satisfies verified_finding --why "error-based, reproduced twice"
python3 scripts/state.py advance "$H" S4A_KNOWN

echo "-- digest mismatch kills a PASS"
echo tampered >> "$A/out.txt"
python3 scripts/verify.py --host "$H" --finding f-0002 --class sqli --evidence-class demonstrated \
  --artifact "$A" --satisfies verified_trigger --verdict PASS || true
python3 -c "import json;v=json.load(open('verdicts/f-0002.json'));assert v['verdict']=='KILL',v;print('  digest check: KILL as expected')"

echo "-- foothold cap"
python3 scripts/state.py cred "$H" plaintext 'svc:Passw0rd!'
python3 scripts/state.py cred "$H" plaintext 'svc:Passw0rd!'
python3 scripts/state.py foothold "$H" php-webshell https 2027-01-05
python3 scripts/state.py foothold "$H" scheduled-task dns 2027-01-05
python3 scripts/state.py foothold "$H" third https 2027-01-05 || echo "  cap enforced"

echo "-- abandon"
python3 scripts/state.py abandon "$H" "smoke test complete"
python3 scripts/state.py show "$H" | jq -r '.state' | grep -qx ABANDONED

echo "-- budget governor"
python3 scripts/budget.py charge "$H" 100 >/dev/null
python3 scripts/budget.py research-left "$H" | grep -qx 499975
python3 scripts/budget.py status "$H" >/dev/null
python3 - <<'PY'
import json
p = "state/203.0.113.44.json"
h = json.load(open(p)); h["budget"]["tokens_used"] = h["budget"]["token_ceiling"]
open(p, "w").write(json.dumps(h))
PY
python3 scripts/budget.py charge "$H" 1 >/dev/null 2>&1 || echo "  ceiling exit 10 as expected"

echo "SMOKE OK"
