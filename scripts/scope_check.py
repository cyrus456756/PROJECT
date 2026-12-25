#!/usr/bin/env python3
"""scope_check.py — refuse anything outside scope.yaml.

  scope_check.py --host foo.acme.com
  scope_check.py --url https://foo.acme.com/api
  scope_check.py --cidr 203.0.113.0/24
  scope_check.py --all                # validate the scope file itself

Exit 0 in scope, 1 out of scope, 2 malformed scope.
Note: resolve is DNS-only (no packets to the target beyond the resolver).
"""
import ipaddress
import json
import os
import re
import socket
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def find_scope():
    env = os.environ.get("SCOPE_FILE")
    if env and os.path.exists(env):
        return env
    eng = os.path.join(ROOT, "engagements", "current")
    if os.path.isdir(eng):
        p = os.path.join(eng, "scope.yaml")
        if os.path.exists(p):
            return p
    p = os.path.join(ROOT, "harness", "scope.yaml")
    return p if os.path.exists(p) else None


def load(path):
    """Minimal YAML reader for the flat-ish shape scope.yaml uses (no deps)."""
    try:
        import yaml  # type: ignore
        with open(path) as f:
            return yaml.safe_load(f) or {}
    except ImportError:
        return _tiny_yaml(open(path).read())


def _tiny_yaml(text):
    out, section, sub = {}, None, None
    for raw in text.splitlines():
        line = raw.split("#", 1)[0].rstrip()
        if not line.strip():
            continue
        if not raw.startswith((" ", "\t")) and line.endswith(":"):
            section = line[:-1].strip()
            out[section] = {} if section in ("exclusions", "noise_ceiling", "value", "stop_rules") else []
            sub = None
            continue
        if re.match(r"^\s{2,}\S", raw) and section:
            m = re.match(r"^\s+([\w-]+):\s*(.*)$", raw.split("#")[0].rstrip())
            if m and isinstance(out[section], dict):
                k, v = m.group(1), m.group(2).strip()
                out[section][k] = _coerce(v)
            elif m and sub is None:
                sub = m.group(1)
                out[section] = out.get(section) or {}
        elif section and isinstance(out[section], list):
            v = line.strip()
            if v.startswith("- "):
                out[section].append(v[2:].strip().strip("\"'"))
    return out


def _coerce(v):
    v = v.strip().strip("\"'")
    if re.fullmatch(r"-?\d+", v):
        return int(v)
    if re.fullmatch(r"-?\d*\.\d+", v):
        return float(v)
    if v.lower() in ("true", "false"):
        return v.lower() == "true"
    if v.startswith("[") and v.endswith("]"):
        return [x.strip().strip("\"'") for x in v[1:-1].split(",") if x.strip()]
    return v


def as_networks(values):
    nets = []
    for v in values or []:
        try:
            nets.append(ipaddress.ip_network(str(v), strict=False))
        except ValueError:
            pass
    return nets


def main(argv):
    scope_path = find_scope()
    if not scope_path:
        print("scope_check: no scope file", file=sys.stderr)
        return 2
    s = load(scope_path)

    allowed = as_networks(s.get("allowed_cidrs"))
    hosts_allow = {str(h).lower() for h in (s.get("allowed_hosts") or [])}
    exc = s.get("exclusions") or {}
    exc_nets = as_networks(exc.get("cidrs"))
    exc_hosts = {str(h).lower() for h in (exc.get("hosts") or [])}

    if "--all" in argv:
        if not allowed and not hosts_allow:
            print("scope_check: no allowed_cidrs or allowed_hosts", file=sys.stderr)
            return 2
        print(f"scope ok: {len(allowed)} cidrs, {len(hosts_allow)} hosts, "
              f"{len(exc_nets)} excluded cidrs")
        return 0

    target = None
    for flag in ("--host", "--cidr"):
        if flag in argv:
            target = argv[argv.index(flag) + 1]
    if "--url" in argv:
        import urllib.parse
        target = urllib.parse.urlsplit(argv[argv.index("--url") + 1]).hostname

    if not target:
        print("scope_check: need --host/--url/--cidr", file=sys.stderr)
        return 2

    # a range is in scope only if it sits entirely inside one allowed network
    try:
        probe = ipaddress.ip_network(target, strict=False)
        if probe.num_addresses > 1 and "/" in target:
            if any(probe.subnet_of(n) for n in allowed):
                print(f"IN: {probe} inside allowed range")
                return 0
            print(f"OUT: {probe} not fully inside allowed_cidrs")
            return 1
    except ValueError:
        pass

    t = target.lower().rstrip(".")

    if t in exc_hosts:
        print(f"OUT: {t} explicitly excluded")
        return 1
    if t in hosts_allow:
        print(f"IN: {t} allowlisted")
        return 0

    ips = []
    try:
        ips = [ipaddress.ip_address(t)]
    except ValueError:
        try:
            ips = list({ipaddress.ip_address(a[4][0]) for a in socket.getaddrinfo(t, None)})
        except socket.gaierror:
            print(f"UNRESOLVED: {t}")
            return 1

    for ip in ips:
        if any(ip in n for n in exc_nets):
            print(f"OUT: {t} -> {ip} excluded cidr")
            return 1
        if not any(ip in n for n in allowed) and t not in hosts_allow:
            print(f"OUT: {t} -> {ip} not in allowed_cidrs")
            return 1
    print(f"IN: {t} -> {','.join(map(str, ips))}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
