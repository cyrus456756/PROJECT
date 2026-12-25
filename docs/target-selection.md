# Target selection — pick by bug availability

Do this before recon. It raises the hit rate more than any installed tool.

## The filter

| Signal | Weight |
|---|---|
| stack has advisories from the last 90 days **without a public PoC** | ++ |
| version drift: fingerprint is ≥2 minor versions behind the vendor's current | ++ |
| appliance/edge device (Citrix, Fortinet, Ivanti, Pulse, Exchange, MOVEit-class) | ++ |
| source available (GitHub org, open-core) → diffable | + |
| custom TLS stack (harder to fingerprint, but also under-tested by tooling) | + |
| self-hosted, unmanaged (no cloud WAF in front) | + |
| famous CVEs already patched last quarter | − |
| device-bound MFA on everything, no legacy auth | − (stealth cost, not exclusion) |
| WAF + full CDN in front of everything, no origin leak | − |

## Output of this step

A ranked host list **before** any packet, justified per row: which advisory, which version, why
the PoC gap is plausible. Store as `engagements/current/targets.md`.

## Scoring in-run

The value function in `scope.yaml` is the in-run version of this. `unweaponized_1day_candidate`
scores 25 vs `banner_only` 5 — the machine prefers a host it can break to a host that looks
interesting.

## Cut rule

A branch below `branch_cut_below_points_per_min` (0.4) for two ticks is cut. Target selection is
the cheapest place to spend effort and the only place where a wrong choice is unrecoverable
inside the wall clock.
