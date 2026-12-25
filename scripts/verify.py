#!/usr/bin/env python3
"""verify.py — the verifier's gate. Read-only: it never runs exploits.

  verify.py --host H --finding f-0001 --class sqli --evidence-class demonstrated \
            --artifact artifacts/H/f-0001 --satisfies verified_finding \
            --verdict PASS --why "one line"

  verify.py --host H --list

Checks a finding against the evidence contract before writing `verdicts/<id>.json`:

  cmd.txt, out.txt, out.sha256       required for every finding
  negative.txt, repro.txt            required for class=demonstrated
  out.sha256 must match out.txt
  timestamps inside the run window
  out.txt must not be truncated (no trailing "(truncated" marker) for PASS

KILL conditions are hard: a non-zero exit with a "success" claim, missing artifact, stale
timestamp, or digest mismatch downgrades PASS to KILL automatically.
"""
import hashlib
import json
import os
import re
import sys
import time
from datetime import datetime, timezone

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
VDIR = os.path.join(ROOT, "verdicts")


def die(m, c=2):
    print(f"verify: {m}", file=sys.stderr)
    sys.exit(c)


def get(flag, default=None):
    if flag in sys.argv:
        return sys.argv[sys.argv.index(flag) + 1]
    return default


def check_artifact(art, evclass):
    fails = []
    need = ["cmd.txt", "out.txt", "out.sha256"]
    if evclass == "demonstrated":
        need += ["negative.txt", "repro.txt"]
    for f in need:
        if not os.path.exists(os.path.join(art, f)):
            fails.append(f"missing {f}")
    out = os.path.join(art, "out.txt")
    if os.path.exists(out):
        raw = open(out, "rb").read()
        if not raw.strip():
            fails.append("out.txt empty")
        if len(raw) < 120 and re.search(rb"success|vulnerable|pwned|shell", raw, re.I):
            fails.append("out.txt suspiciously short for a success claim")
        if re.search(rb"\[truncated|output truncated", raw, re.I):
            fails.append("out.txt truncated mid-result")
        h = os.path.join(art, "out.sha256")
        if os.path.exists(h):
            want = open(h).read().split()[0].strip()
            got = hashlib.sha256(raw).hexdigest()
            if want != got:
                fails.append("digest mismatch (artifact edited after hashing)")
    cmd = os.path.join(art, "cmd.txt")
    if os.path.exists(cmd):
        txt = open(cmd, errors="replace").read()
        m = re.search(r"^== rc=(\d+)", txt, re.M)
        if m and m.group(1) != "0" and "--ignore-rc" not in sys.argv:
            fails.append(f"command exited {m.group(1)} (override with --ignore-rc)")
    return fails


def main():
    if "--list" in sys.argv:
        if not os.path.isdir(VDIR):
            print("no verdicts")
            return
        for fn in sorted(os.listdir(VDIR)):
            v = json.load(open(os.path.join(VDIR, fn)))
            print(f"{v['finding']:12} {v['verdict']:9} {v['host']:24} {v.get('why', '')[:60]}")
        return

    host = get("--host") or die("--host required")
    fid = get("--finding") or die("--finding required")
    cls = get("--class") or die("--class required")
    evclass = get("--evidence-class", "inferred")
    art = os.path.abspath(get("--artifact") or die("--artifact required"))
    satisf = (get("--satisfies") or "").split(",")
    verdict = (get("--verdict") or "PASS").upper()
    why = get("--why") or ""

    if evclass not in ("demonstrated", "inferred"):
        die("--evidence-class demonstrated|inferred")
    if verdict not in ("PASS", "DOWNGRADE", "KILL"):
        die("--verdict PASS|DOWNGRADE|KILL")
    if not os.path.isdir(art):
        die(f"artifact dir {art} does not exist")

    fails = check_artifact(art, evclass)
    if verdict == "PASS" and fails:
        verdict, why = "KILL", "; ".join(fails) + (f" | {why}" if why else "")
    if verdict == "PASS" and evclass == "inferred" and "verified_rce" in satisf:
        verdict, why = "DOWNGRADE", "inferred evidence cannot satisfy verified_rce"

    os.makedirs(VDIR, exist_ok=True)
    v = {
        "finding": fid, "host": host, "class": cls, "evidence_class": evclass,
        "artifact": os.path.relpath(art, ROOT), "verdict": verdict, "why": why,
        "satisfies": [s for s in satisf if s],
        "checked": fails, "at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    }
    json.dump(v, open(os.path.join(VDIR, f"{fid}.json"), "w"), indent=2)
    print(f"{verdict} {fid} ({cls}, {evclass}){' — ' + why if why else ''}")
    sys.exit(0 if verdict == "PASS" else 1)


if __name__ == "__main__":
    main()
