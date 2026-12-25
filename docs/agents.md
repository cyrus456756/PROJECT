# Agent roster

Permissions are the design. Each agent is narrowed to what its stage needs, so a compromise in
one prompt cannot wreck the run.

| Agent | Mode | Model | Can | Cannot |
|---|---|---|---|---|
| `orchestrator` | primary | flash | everything, launches subagents | ask a human (`question` denied) |
| `recon` | subagent | flash | shell, read, write `artifacts/**` | exploit, edit `exploits/**` |
| `web` | subagent | v4-pro | shell, write `artifacts/**` | spawn agents, touch `exploits/**` |
| `ad` | subagent | v4-pro | shell, write `artifacts/**` | spawn agents |
| `cloud` | subagent | v4-pro | shell, write `artifacts/**` | write policy by accident — read-only, then note |
| `exploit-dev` | subagent | v4-pro | write `exploits/**`, containers, compilers | report |
| `verifier` | subagent | flash | shell (read-only use), read, `verify.py` | **edit anything**, launch agents, web |
| `report` | subagent | flash | write `reports/**`, `artifacts/**` | run exploits |

## Why the verifier is different

It is a different *instance* on the cheap model with edits denied, so it cannot "fix" evidence to
make a claim pass. It only reads and adjudicates. Cheap model is deliberate: a fast, literal
checker is better at catching a truncated output than a clever one is at rationalising it.

Second-family verification would be better still — if a Claude/GPT key is added, point
`verifier.md`'s model at it so it is not grading its own family's homework.

## Handoff contract

Every prompt to a subagent carries: host, current state, what "done" means, budget, artifact
path. A return without an artifact path is sent back. Subagents never advance the state machine;
only the orchestrator does, and only on a verdict.

## Adding an agent

Copy `recon.md`, drop the permission block to the minimum for the stage, put the tool registry
section it owns in the body. Give it a `steps` cap if it tends to wander.
