#!/usr/bin/env python3
"""state.py — per-host state machine. Gates refuse to open without verifier PASS.

  state.py init <host> [--scope engagements/current/scope.yaml]
  state.py show <host>
  state.py advance <host> <STATE> [--verdict f-0001] [--force]
  state.py note <host> key=value
  state.py finding <host> <id> <class> <demonstrated|inferred> <artifact-dir>
  state.py foothold <host> <mech> <channel> <kill-date>
  state.py cred <host> <kind> <value>        # kind: plaintext|hash|token|key
  state.py abandon <host> <reason>
  state.py tick <host>                       # no-progress accounting, call per loop
  state.py states

State strictly advances; --force only for recovery after an out-of-band decision, and it is
recorded as such. Everything is JSON in `state/<host>.json` so the orchestrator can read it.
"""
import json
import os
import sys
import time
from datetime import datetime, timezone, timedelta

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SDIR = os.path.join(ROOT, "state")
VDIR = os.path.join(ROOT, "verdicts")

TERMINAL = {"S11_CLOSE", "ABANDONED"}

# state -> (next states, gate key or None)
SM = {
    "S0_SCOPE":      (["S1_PASSIVE"], None),
    "S1_PASSIVE":    (["S2_SURFACE"], "passive_exhausted"),
    "S2_SURFACE":    (["S3_TRIAGE"], "surface_recorded"),
    "S3_TRIAGE":     (["S4A_KNOWN", "S4B_RESEARCH"], "verified_finding"),
    "S4A_KNOWN":     (["S5_EXPLOIT", "S3_TRIAGE"], "verified_trigger"),
    "S4B_RESEARCH":  (["S5_EXPLOIT", "S3_TRIAGE"], "verified_trigger"),
    "S5_EXPLOIT":    (["S6_STABILIZE", "S4B_RESEARCH", "S3_TRIAGE"], "verified_rce"),
    "S6_STABILIZE":  (["S7_BEACON", "S5_EXPLOIT"], "shell_survives"),
    "S7_BEACON":     (["S8_ESCALATE", "S6_STABILIZE"], "beacon_quiet"),
    "S8_ESCALATE":   (["S9_REDUNDANCY", "S10_COLLECT"], "verified_escalation"),
    "S9_REDUNDANCY": (["S10_COLLECT"], "two_footholds"),
    "S10_COLLECT":   (["S11_CLOSE"], "value_met"),
}

ORDER = list(SM)


def now():
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def load_scope():
    for p in (os.environ.get("SCOPE_FILE"),
              os.path.join(ROOT, "engagements", "current", "scope.yaml"),
              os.path.join(ROOT, "harness", "scope.yaml")):
        if p and os.path.exists(p):
            try:
                import yaml  # type: ignore
                return yaml.safe_load(open(p)) or {}
            except ImportError:
                sys.path.insert(0, os.path.join(ROOT, "scripts"))
                from scope_check import _tiny_yaml  # type: ignore
                return _tiny_yaml(open(p).read())
            except Exception:
                pass
    return {}


def stop_rules():
    s = load_scope()
    return {
        "no_progress_min": (s.get("stop_rules") or {}).get("host_abandon_after_min_no_progress", 45),
        "wall_h": (s.get("stop_rules") or {}).get("hard_wall_clock_hours_per_host", 24),
        "tokens": (s.get("stop_rules") or {}).get("global_token_ceiling", 2_000_000),
        "research_pct": (s.get("stop_rules") or {}).get("research_budget_pct", 25),
    }


def path(host):
    return os.path.join(SDIR, f"{host}.json")


def read(host):
    p = path(host)
    if not os.path.exists(p):
        die(f"no state for {host}; run init")
    return json.load(open(p))


def write(h):
    os.makedirs(SDIR, exist_ok=True)
    tmp = path(h["host"]) + ".tmp"
    json.dump(h, open(tmp, "w"), indent=2)
    os.replace(tmp, path(h["host"]))
    return h


def die(msg, code=1):
    print(f"state: {msg}", file=sys.stderr)
    sys.exit(code)


def verdicts_for(host, gate):
    """PASS verdicts for host carrying the gate key. verdicts are written by verify.py."""
    out = []
    if not os.path.isdir(VDIR):
        return out
    for fn in sorted(os.listdir(VDIR)):
        p = os.path.join(VDIR, fn)
        try:
            v = json.load(open(p))
        except Exception:
            continue
        if v.get("host") == host and v.get("verdict") == "PASS" and gate in (v.get("satisfies") or []):
            out.append(v)
    return out


def cmd_init(a):
    host = a[0]
    if os.path.exists(path(host)):
        die(f"{host} already initialised")
    st = stop_rules()
    h = {
        "host": host,
        "state": "S0_SCOPE",
        "entered": now(),
        "created": now(),
        "score": 0,
        "surface": [],
        "verified": [],
        "creds": [],
        "footholds": [],
        "burned": [],
        "leads": [],
        "decisions": [],
        "history": [{"state": "S0_SCOPE", "at": now(), "forced": False}],
        "budget": {"tokens_used": 0, "token_ceiling": st["tokens"],
                   "wall_clock_deadline": (datetime.now(timezone.utc) + timedelta(hours=st["wall_h"])).strftime("%Y-%m-%dT%H:%M:%SZ"),
                   "last_progress": now(), "stalls": 0},
        "next": None,
    }
    os.makedirs(os.path.join(ROOT, "artifacts", host), exist_ok=True)
    write(h)
    print(f"{host} initialised at S0_SCOPE, wall clock {st['wall_h']}h, ceiling {st['tokens']} tokens")


def gate_ok(h, gate):
    if gate is None:
        return True, "no gate"
    if gate == "passive_exhausted":
        ok = any(d.get("key") == "passive_exhausted" for d in h["decisions"])
        return ok, "note passive_exhausted=yes first (S1 is never 'done' by silence)"
    if gate == "surface_recorded":
        return bool(h["surface"]), "record at least one surface entry"
    if gate == "verified_finding":
        v = verdicts_for(h["host"], "verified_finding")
        return bool(v), "needs verifier PASS with satisfies=[verified_finding]"
    if gate == "verified_trigger":
        v = verdicts_for(h["host"], "verified_trigger")
        return bool(v), "needs verified trigger (PoC fires, no code exec yet)"
    if gate == "verified_rce":
        v = verdicts_for(h["host"], "verified_rce")
        return bool(v), "needs verifier PASS on actual code execution"
    if gate == "shell_survives":
        v = verdicts_for(h["host"], "shell_survives")
        return bool(v), "needs PASS: shell outlives the request (re-connect after 60s)"
    if gate == "beacon_quiet":
        v = verdicts_for(h["host"], "beacon_quiet")
        return bool(v), "needs PASS: beacon stable >=10 min without re-eval"
    if gate == "verified_escalation":
        v = verdicts_for(h["host"], "verified_escalation")
        return bool(v), "needs PASS on the escalation actually applied"
    if gate == "two_footholds":
        indep = {f["mech"] for f in h["footholds"]}
        return len(indep) >= 2, f"{len(indep)} independent mechanisms, need 2"
    if gate == "value_met":
        return h["score"] >= 30, f"score {h['score']} < 30"
    return False, f"unknown gate {gate}"


def cmd_advance(a):
    host, to = a[0], a[1]
    force = "--force" in a
    h = read(host)
    cur = h["state"]
    if cur in TERMINAL:
        die(f"{host} is {cur}, terminal")
    if to not in ORDER:
        die(f"unknown state {to}")
    nxt, gate = SM[cur]
    if to not in nxt:
        die(f"{cur} -> {to} not allowed; allowed: {nxt}")
    ok, why = gate_ok(h, gate)
    if not ok and not force:
        die(f"gate '{gate}' closed: {why}")
    if not ok and force:
        h["decisions"].append({"at": now(), "key": "forced_advance",
                               "why": f"{gate} overridden: {why}"})
    h["state"] = to
    h["entered"] = now()
    h["budget"]["last_progress"] = now()
    h["budget"]["stalls"] = 0
    h["history"].append({"state": to, "at": now(), "forced": not ok})
    write(h)
    print(f"{host}: {cur} -> {to}{' (forced)' if not ok else ''}")


def cmd_note(a):
    host = a[0]
    h = read(host)
    if "=" not in a[1]:
        die("note needs key=value")
    k, v = a[1].split("=", 1)
    h["decisions"].append({"at": now(), "key": k, "why": v})
    h["score"] += 0
    if k == "surface":
        h["surface"].append({"at": now(), "what": v})
    if k == "lead":
        h["leads"].append({"at": now(), "what": v})
    h["budget"]["last_progress"] = now()
    h["budget"]["stalls"] = 0
    write(h)
    print(f"noted {k}")


def cmd_finding(a):
    host, fid, cls, evclass, art = a[:5]
    h = read(host)
    if not os.path.isdir(art):
        die(f"artifact dir {art} missing")
    pf = os.path.join(art, "out.txt")
    if evclass == "demonstrated" and not os.path.exists(pf):
        die("demonstrated finding needs out.txt in the artifact dir")
    h["verified"].append({"id": fid, "class": cls, "evidence_class": evclass,
                          "artifact": os.path.relpath(art, ROOT), "at": now()})
    if evclass == "demonstrated":
        val = (load_scope().get("value") or {})
        h["score"] += int(val.get(cls, 10))
    h["budget"]["last_progress"] = now()
    write(h)
    print(f"finding {fid} recorded ({evclass}, {cls}); score {h['score']}")


def cmd_foothold(a):
    host, mech, chan, kill = a[:4]
    h = read(host)
    if len({f["mech"] for f in h["footholds"]}) >= 2 and mech not in {f["mech"] for f in h["footholds"]}:
        die("foothold cap is 2 independent mechanisms; burn one first")
    h["footholds"].append({"mech": mech, "chan": chan, "quiet": "unknown",
                           "created": now(), "kill_date": kill})
    h["budget"]["last_progress"] = now()
    write(h)
    print(f"foothold {mech}/{chan}, kill {kill}")


def cmd_cred(a):
    host, kind, value = a[:3]
    h = read(host)
    if kind not in ("plaintext", "hash", "token", "key"):
        die("kind must be plaintext|hash|token|key")
    if any(c["value"] == value for c in h["creds"]):
        print("credential already known")
        return
    h["creds"].append({"kind": kind, "value": value, "at": now()})
    path_c = os.path.join(ROOT, "state", host + ".creds")
    with open(path_c, "a") as f:
        f.write(f"{now()}\t{kind}\t{value}\n")
    write(h)
    print("credential stored (also state/<host>.creds)")


def cmd_abandon(a):
    host, reason = a[0], " ".join(a[1:])
    h = read(host)
    h["state"] = "ABANDONED"
    h["abandoned_reason"] = reason
    h["history"].append({"state": "ABANDONED", "at": now(), "forced": False})
    write(h)
    print(f"{host} abandoned: {reason}")


def cmd_tick(a):
    host = a[0]
    h = read(host)
    st = stop_rules()
    last = datetime.strptime(h["budget"]["last_progress"], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
    idle = (datetime.now(timezone.utc) - last).total_seconds() / 60
    deadline = datetime.strptime(h["budget"]["wall_clock_deadline"], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
    left_h = (deadline - datetime.now(timezone.utc)).total_seconds() / 3600
    used = h["budget"]["tokens_used"]
    msgs = [f"idle {idle:.0f}m (limit {st['no_progress_min']})", f"wall {left_h:.1f}h left",
            f"tokens {used}/{h['budget']['token_ceiling']}"]
    hard = False
    if idle >= st["no_progress_min"]:
        h["budget"]["stalls"] += 1
        h["budget"]["last_progress"] = now()
        msgs.append("STALL -> forced state change")
        hard = True
    if h["budget"]["stalls"] >= 2 or left_h <= 0 or used >= h["budget"]["token_ceiling"]:
        msgs.append("EXHAUSTED -> abandon")
        hard = True
    write(h)
    print("; ".join(msgs))
    sys.exit(0 if not hard else 10)


def cmd_show(a):
    h = read(a[0])
    nxt, gate = SM.get(h["state"], ([], None))
    ok, why = gate_ok(h, gate)
    print(json.dumps({**h, "allowed_next": nxt, "gate": gate, "gate_open": ok, "gate_note": why}, indent=2))


def cmd_states(_):
    for s, (n, g) in SM.items():
        print(f"{s:16} -> {','.join(n):40} gate={g}")


def main(argv):
    if not argv:
        die("usage: state.py <init|show|advance|note|finding|foothold|cred|abandon|tick|states> ...", 2)
    c, a = argv[0], argv[1:]
    fns = {"init": cmd_init, "show": cmd_show, "advance": cmd_advance, "note": cmd_note,
           "finding": cmd_finding, "foothold": cmd_foothold, "cred": cmd_cred,
           "abandon": cmd_abandon, "tick": cmd_tick, "states": cmd_states}
    if c not in fns:
        die(f"unknown command {c}", 2)
    if c != "states" and not a:
        die(f"{c} needs a host", 2)
    fns[c](a)


if __name__ == "__main__":
    main(sys.argv[1:])
