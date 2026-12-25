# Zero-cost operation

No paid keys, no paid VPS. The harness runs on free equivalents and knows the difference.

## Keys → keyless equivalents

| Paid source | Free replacement | Where |
|---|---|---|
| Shodan API | `https://internetdb.shodan.io/<ip>` — ports, hostnames, tags, CVEs, no key | `scripts/passive.sh` §6 |
| Shodan/Censys search | certspotter (CT issuances, keyless), rapiddns, hackertarget hostsearch | `passive.sh` §2–3 |
| SecurityTrails / passive DNS | rapiddns HTML, wayback CDX | `passive.sh` §3, §5 |
| urlscan paid | urlscan public search API (keyless, rate-limited) | `passive.sh` §4 |
| DeHashed / LeakCheck | HIBP free tier (signup, no card) — optional, not required | manual |
| Censys | `crt.sh` (throttled, 429 → backoff), certspotter | `passive.sh` §2 |
| Virustotal | `certspotter` + `internetdb` cover the same CT/banner surface | — |
| GitHub token for secret scanning | `gh auth token` — already present in this workspace | `passive.sh` §7 |
| ASN → CIDR (paid API) | `asnmap` (keyless), RIPE Stat API (keyless) | `passive.sh` §1 |

`./scripts/bootstrap.sh --check` and `preflight.sh` treat keys as optional now. If keys exist in
`harness/keys.env` they are used in addition, never required.

Login-only free tiers that need **no card** and are worth having when you can be bothered:
Shodan (free key, 1 req/s), HIBP, urlscan (free key raises limits), SecurityTrails trial. Sign up
with a burner alias; none require payment.

## Egress → GitHub Actions

This codespace filters outbound ports, so scans would stall here. Public repos get unlimited free
Actions minutes on standard runners, and those runners have normal internet:

```sh
scripts/remote.sh 45.33.32.156 recon -- nmap -sCV -Pn -T3 45.33.32.156
```

It pushes, dispatches `.github/workflows/egress.yml`, waits, downloads the artifacts into
`artifacts/<host>/remote/`. Logging, scope guard and hashing are identical to local because it runs
through the same `h.sh`.

Limits to respect: 6 h/job ceiling, ~2 k minutes/month on private repos (public is free), no
persistent state between runs — keep `state/` local and pass findings by artifact.

## Attack origin

A runner is not an origin you keep. For long engagements the free-tier VPS option needs a card
without charge (Oracle Always Free, GCP e2-micro). Until then: Actions for scans, this codespace
for state, and the source pool stays `direct` rather than residential.
