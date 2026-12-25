#!/usr/bin/env python3
"""oob.py — manage interactsh and make polling push not pull.

  oob.py start <host>          # background interactsh-client, writes artifacts/<host>/oob.txt
  oob.py poll <host>           # gate after every injection: exit 0 if anything new
  oob.py stop <host>

If `notify` is installed and NOTIFY_URL is set, new interactions are pushed; the file is still
the source of truth. Exit 1 from poll means "nothing new" — that is not a failure, it is a
negative result and it must be recorded.
"""
import os
import re
import signal
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def art(host):
    d = os.path.join(ROOT, "artifacts", host)
    os.makedirs(d, exist_ok=True)
    return d


def pidfile(host):
    return os.path.join(art(host), ".oob.pid")


def start(host):
    if os.path.exists(pidfile(host)):
        print("oob already running")
        return
    out = os.path.join(art(host), "oob.txt")
    log = open(os.path.join(art(host), "oob.client.log"), "ab")
    p = subprocess.Popen(
        ["interactsh-client", "-o", out, "-v", "-json"],
        stdout=log, stderr=log, start_new_session=True,
    )
    open(pidfile(host), "w").write(str(p.pid))
    print(f"oob started pid {p.pid} -> {os.path.relpath(out, ROOT)}")
    # give it a moment to register a domain, then surface it
    time.sleep(4)
    dom = os.path.join(art(host), "oob.domain")
    m = re.search(rb"([a-z0-9]{20,}\.oast\.[a-z]+)", open(out, "rb").read()[-8000:] if os.path.exists(out) else b"")
    if m:
        open(dom, "w").write(m.group(1).decode())
        print(f"oob domain: {m.group(1).decode()}")
    else:
        print("oob domain not captured yet; check oob.client.log")


def poll(host):
    out = os.path.join(art(host), "oob.txt")
    if not os.path.exists(out):
        print("no oob file")
        return 1
    seen_f = os.path.join(art(host), ".oob.seen")
    seen = set(open(seen_f).read().split()) if os.path.exists(seen_f) else set()
    lines = [l for l in open(out, errors="replace").read().splitlines() if l.strip()]
    new = [l for l in lines if l not in seen]
    if not new:
        print(f"oob: nothing new ({len(lines)} total)")
        return 1
    open(seen_f, "a").write("\n".join(new) + "\n")
    for l in new[-10:]:
        print(l[:300])
    url = os.environ.get("NOTIFY_URL")
    if url and os.path.exists(os.path.join(ROOT, "scripts", "notify.sh")):
        subprocess.run([os.path.join(ROOT, "scripts", "notify.sh"), f"OOB {host}: {len(new)} new"],
                       check=False)
    print(f"oob: {len(new)} NEW")
    return 0


def stop(host):
    pf = pidfile(host)
    if not os.path.exists(pf):
        print("not running")
        return
    try:
        os.kill(int(open(pf).read().strip()), signal.SIGTERM)
    except ProcessLookupError:
        pass
    os.remove(pf)
    print("oob stopped")


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit("usage: oob.py start|poll|stop <host>")
    sys.exit({"start": start, "poll": poll, "stop": stop}[sys.argv[1]](sys.argv[2]) or 0)
