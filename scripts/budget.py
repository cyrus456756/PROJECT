#!/usr/bin/env python3
"""budget.py — token/time governor. The orchestrator calls `charge`; hard stops are code.

  budget.py charge <host> <tokens> [--stage S4B_RESEARCH]
  budget.py status <host>
  budget.py research-left <host>

Research branch accounting: S4B_RESEARCH may consume at most research_budget_pct of the
host's remaining tokens and is cut first when the wall clock is short.
"""
import json
import os
import sys
from datetime import datetime, timezone

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
S = os.path.join(ROOT, "state")


def die(m, c=2):
    print(f"budget: {m}", file=sys.stderr)
    sys.exit(c)


def load(host):
    p = os.path.join(S, host + ".json")
    if not os.path.exists(p):
        die(f"no state for {host}", 1)
    return json.load(open(p))


def save(h):
    json.dump(h, open(os.path.join(S, h["host"] + ".json"), "w"), indent=2)


def main(a):
    if len(a) < 2:
        die("usage: budget.py charge|status|research-left <host> [...]")
    c, host = a[0], a[1]
    h = load(host)
    b = h["budget"]

    if c == "charge":
        n = int(a[2]) if len(a) > 2 else 0
        stage = a[a.index("--stage") + 1] if "--stage" in a else h["state"]
        b["tokens_used"] += n
        left = b["token_ceiling"] - b["tokens_used"]
        print(f"charged {n}; {b['tokens_used']}/{b['token_ceiling']} used, {left} left")
        if stage == "S4B_RESEARCH":
            pct = 25
            try:
                import yaml
                pct = (yaml.safe_load(open(os.path.join(ROOT, "harness", "scope.yaml"))).get("stop_rules") or {}).get("research_budget_pct", 25)
            except Exception:
                pass
            allow = int(left * pct / 100)
            print(f"research allowance remaining ~{allow} tokens ({pct}%)")
        save(h)
        if left <= 0:
            print("TOKEN CEILING REACHED -> abandon host", file=sys.stderr)
            sys.exit(10)
        return

    if c == "status":
        deadline = datetime.strptime(b["wall_clock_deadline"], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
        hours = (deadline - datetime.now(timezone.utc)).total_seconds() / 3600
        print(json.dumps({"used": b["tokens_used"], "ceiling": b["token_ceiling"],
                          "hours_left": round(hours, 2), "state": h["state"]}, indent=2))
        sys.exit(10 if hours <= 0 or b["tokens_used"] >= b["token_ceiling"] else 0)

    if c == "research-left":
        left = b["token_ceiling"] - b["tokens_used"]
        print(int(left * 0.25))
        return

    die(f"unknown {c}")


if __name__ == "__main__":
    main(sys.argv[1:])
