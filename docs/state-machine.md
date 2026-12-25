# The state machine

Strictly forward. Every gate is code (`scripts/state.py`), and a gate opens only on a verifier
PASS. `--force` exists for recovery and is recorded as forced in `history`.

## States

| State | Purpose | Gate in |
|---|---|---|
| `S0_SCOPE` | scope loaded, validated, OOB up | — |
| `S1_PASSIVE` | quiet ASM: shodan/ct/dns-history/wayback/github | note `passive_exhausted=yes` |
| `S2_SURFACE` | rate-limited active recon, top-1000 only | ≥1 surface entry |
| `S3_TRIAGE` | rank by *bug availability* (unweaponized 1-day first) | verifier PASS `verified_finding` |
| `S4A_KNOWN` | retarget a public PoC | PASS `verified_trigger` |
| `S4B_RESEARCH` | diff/fuzz/source-audit a novel bug | PASS `verified_trigger` |
| `S5_EXPLOIT` | execution | PASS `verified_rce` |
| `S6_STABILIZE` | TTY, egress test, survive a reconnect | PASS `shell_survives` |
| `S7_BEACON` | implant quiet ≥10 min | PASS `beacon_quiet` |
| `S8_ESCALATE` | creds → graph → privesc | PASS `verified_escalation` |
| `S9_REDUNDANCY` | second mechanism, different channel | 2 independent mechanisms |
| `S10_COLLECT` | value harvest, exfil | score ≥ 30 |
| `S11_CLOSE` | cleanup, findings, exfil log | — |

Regression edges exist and are normal: `S5 → S4B` when the PoC class is wrong, `S6 → S5` when the
shell dies, `S7 → S6` when the beacon is noisy, `S4x → S3` when the candidate is dead.

## Abandon

`state.py tick` exits 10 on stall or budget exhaustion. Two consecutive 10s = abandon.

```
python3 scripts/state.py tick <host>            # exit 10 → forced state change
python3 scripts/state.py abandon <host> "reason + what survived"
```

On abandon: footholds documented with kill dates, listeners killed unless needed, reason written.

## Why the ordering is not negotiable

- Passive before active: burning the WAF on a host nobody is watching is the #1 autonomous failure.
- Triage before weaponization: the perimeter with three unweaponized 1-days beats the one with ten
  patched famous CVEs. Ranking is the highest-leverage step in the whole run.
- Stabilize before beacon: a shell that dies with the request is not access, it is a screenshot.
- Redundancy before collection: touching data is what gets you noticed and evicted.

## Stealth coupling

Noisy work (sprays, dir bruteforce, exploitation) queues for the target's business hours. Quiet
work (dns, tls probes, single-request checks) runs anytime. `silence_during_business_hours` in
`opsec.yaml` is the switch; disabling it is a decision, not a default.

## Concurrency

One noisy action per host. Across hosts, `max_concurrent_hosts` (3). Sliver beacons are the only
thing allowed to fire while an action is in flight, and at ≥60s sleep.
