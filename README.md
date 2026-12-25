# HARNESS

Autonomous intrusion harness. Not a pentest checklist — a state machine that sequences
discovery, weaponization, entry, stabilization and escalation under a stealth envelope, with a
verifier gating every promotion.

Design intent: *if the target has a weakness, reach it, get in, hold it.* Full autonomy, stealth
constraint, value function that rewards whatever can be taken rather than a single crown jewel.

## Read order

1. `AGENTS.md` — doctrine. Loaded automatically.
2. `docs/state-machine.md` — states, gates, abandon rules. This is the machine.
3. `harness/tools.md` — the only command registry. Non-interactive forms, timeouts, parse hints.
4. `harness/scope.yaml`, `harness/opsec.yaml` — scope, ceilings, OPSEC envelope.
5. `docs/` — stack, lab, target selection, 1-day playbook.

## Start

```sh
./scripts/bootstrap.sh --check     # real gap report, no changes
./scripts/bootstrap.sh             # install what is missing
cp harness/scope.yaml engagements/current/scope.yaml && $EDITOR engagements/current/scope.yaml
python3 scripts/scope_check.py --all
python3 scripts/state.py init <host>
python3 scripts/oob.py start <host>
```

Then talk to the `orchestrator` agent. It is the default agent; do not hand-drive subagents.

## Layout

```
scripts/    h.sh (logging wrapper) · state.py (gates) · verify.py (adjudication)
            budget.py (governors) · oob.py (interactsh) · scope_check.py (guard)
            bootstrap.sh · newfinding.sh
harness/    scope.yaml · opsec.yaml · tools.md · wordlists/
.opencode/  agents: orchestrator, recon, web, ad, cloud, exploit-dev, verifier, report
docs/       doctrine · stack · state machine · lab · 1-day playbook · target selection
```

## Daily use

```sh
scripts/h.sh <host> <tier> -- <cmd>                       # every command
python3 scripts/state.py show <host>                      # state + gate + budget
python3 scripts/state.py tick <host>                      # exit 10 = act now
python3 scripts/oob.py poll <host>                        # after every injection
python3 scripts/verify.py --list                          # verdicts so far
bash tests/smoke.sh                                       # harness self-test
```

## Hard limits to remember

- `scripts/state.py advance` refuses without a verifier PASS. `--force` is recorded as forced.
- 2 foothold mechanisms max, one passive, short kill date — persistence is detection surface.
- Research branch gets 25% of remaining budget and is cut first.
- 45 min without a new verified fact: forced state change, then abandon.
- Scope guard runs on every wrapped command; out-of-scope hosts do not execute.

## What this still does not do

Device-bound MFA with conditional access invalidates a lot of web and phishing logic. True novel
bugs need a human picking diff candidates. Business logic is agent-written tests, not scanner
output. Appliances with custom TLS stacks break fingerprinting. Rate limiting caps scan width.
