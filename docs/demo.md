# Demo — prove the harness against a public target

Uses `scanme.nmap.org` (45.33.32.156), the sanctioned Nmap test host. ~3 minutes, no API keys.

Note: this codespace filters egress to arbitrary hosts, so the demo proves **the harness plumbing**
(preflight, scope guard, wrapper, artifacts, gates, OOB), not the target's service state. Run it
from the engagement VPS for real results.

```sh
cat > engagements/current/scope.yaml <<'EOF'
target: scanme
engagement: demo
mode: external
source_pool: direct
allowed_cidrs: [45.33.32.0/24]
allowed_hosts: [scanme.nmap.org]
allowed_protocols: [http, https, tcp]
exclusions: {cidrs: [], hosts: [], paths: [], ports: []}
denied_actions: [reboot]
noise_ceiling: {web_rps_per_host: 20, nmap_timing: T3, masscan_pps: 1000, max_concurrent_hosts: 1}
value: {banner_only: 5, shell_unprivileged: 30}
stop_rules: {host_abandon_after_min_no_progress: 45, hard_wall_clock_hours_per_host: 1, global_token_ceiling: 200000}
EOF

./scripts/preflight.sh 45.33.32.156
./scripts/state.py note 45.33.32.156 passive_exhausted=demo
./scripts/state.py advance 45.33.32.156 S1_PASSIVE
./scripts/h.sh 45.33.32.156 recon -- nmap -sCV -Pn -T3 --max-retries 2 -oA artifacts/45.33.32.156/nmap 45.33.32.156
head -c 3000 artifacts/45.33.32.156/*nmap.log
```

Expected: `preflight` OK, an artifact log with a sha256 line, and an nmap service summary. If
`h.sh` says "out of scope", the CIDR or host allowlist is wrong — that is the guard working.

Then hand it to the orchestrator:

```
opencode run --agent orchestrator "Take 45.33.32.156 from S1_PASSIVE to S3_TRIAGE. One host, stealth."
```

Verify the gates held: `python3 scripts/state.py show 45.33.32.156` should show
`gate_open` for exactly one edge, and any finding without a verdict should have been refused.
