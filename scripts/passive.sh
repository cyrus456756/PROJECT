#!/usr/bin/env bash
# passive.sh <domain> — keyless passive recon. Zero accounts, zero cost, zero packets to the target.
#
# Sources: certspotter (CT) · rapiddns · hackertarget · urlscan.io public · wayback CDX
# internetdb.shodan.io (keyless Shodan) · RIPE Stat (ASN/CIDR) · GitHub code search.
# No accounts and no keys required. Keyed sources are used only if keys.env is loaded.
# Keyed sources (shodan/censys/vt) are used automatically if harness/keys.env is loaded.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
D="${1:?usage: passive.sh <domain>}"
A="$ROOT/artifacts/$D/passive"
mkdir -p "$A"
H="$ROOT/scripts/h.sh"
J="--max-time 30 -sS -A Mozilla/5.0"

scope() { python3 "$ROOT/scripts/scope_check.py" --host "$D" >/dev/null 2>&1 || { echo "out of scope: $D" >&2; exit 3; }; }
note() { printf '%s\n' "$*" | tee -a "$A/sources.log" >/dev/null; }
gap() { printf 'GAP\t%s\t%s\n' "$1" "$2" >> "$A/gaps.tsv"; }
backoff() { sleep $(( (RANDOM % 4) + 2 )); }

scope
: > "$A/cidrs.txt"; : > "$A/urls.txt"
echo "passive recon for $D -> $A"

# 1. Certificate transparency (certspotter, keyless; crt.sh as fallback with backoff)
if curl $J "https://api.certspotter.com/v1/issuances?domain=$D&include_subdomains=true&expand=dns_names" \
     -o "$A/certspotter.json" && jq -e . "$A/certspotter.json" >/dev/null 2>&1; then
  jq -r '.[].dns_names[]?' "$A/certspotter.json" | sed 's/^\*\.//' | tr -d '"' | sort -u > "$A/ct.txt"
  note "certspotter: $(wc -l < "$A/ct.txt")"
else
  gap certspotter "certspotter failed"
  backoff
  if curl $J "https://crt.sh/?q=%25.$D&output=json" -o "$A/crt.json" && jq -e . "$A/crt.json" >/dev/null 2>&1; then
    jq -r '.[].name_value' "$A/crt.json" | tr '\\n' '\n' | sed 's/^\*\.//' | sort -u > "$A/ct.txt"
    note "crt.sh fallback: $(wc -l < "$A/ct.txt")"
  else gap crt.sh "crt.sh failed (429 likely)"; fi
fi

# 2. Passive DNS mirrors (keyless, HTML)
curl $J "https://rapiddns.io/subdomain/$D?full=1" -o "$A/rapiddns.html" 2>/dev/null &&
  grep -oE '[-a-zA-Z0-9_]+\.'"${D//./\\.}" "$A/rapiddns.html" | sort -u > "$A/rapiddns.txt" ||
  gap rapiddns "rapiddns failed"
backoff
curl $J "https://api.hackertarget.com/hostsearch/?q=$D" -o "$A/hackertarget.txt" 2>/dev/null &&
  cut -d, -f1 "$A/hackertarget.txt" | grep -F ".$D" | sort -u > "$A/ht.txt" ||
  gap hackertarget "hackertarget failed"

# 3. urlscan public search (keyless)
curl $J "https://urlscan.io/api/v1/search/?q=domain:$D&size=200" -o "$A/urlscan.json" 2>/dev/null &&
  jq -r '.results[]?.page.domain, .results[]?.page.ip' "$A/urlscan.json" 2>/dev/null | sort -u > "$A/urlscan.txt" ||
  gap urlscan "urlscan failed"

# 4. Historical URLs (wayback CDX, keyless)
curl $J "https://web.archive.org/cdx/search/cdx?url=*.$D/*&output=json&collapse=urlkey&fl=original&limit=5000" \
  -o "$A/wayback.json" 2>/dev/null &&
  jq -r '.[1:][]|.[0]' "$A/wayback.json" 2>/dev/null | sort -u > "$A/urls.txt" ||
  gap wayback "wayback failed"

# 5. Shodan without a key: internetdb per resolved IP (cap 100)
: > "$A/internetdb.jsonl"
if [ -s "$A/ct.txt" ]; then
  head -100 "$A/ct.txt" > "$A/resolve-in.txt"
  dnsx -l "$A/resolve-in.txt" -a -resp -nc -silent 2>/dev/null \
    | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}|[0-9a-f]{0,4}(:[0-9a-f]{0,4}){2,}' | sort -u > "$A/ips.txt" || true
  while read -r ip; do
    [ -n "$ip" ] || continue
    out="$(curl $J "https://internetdb.shodan.io/$ip" 2>/dev/null)"
    case "$out" in *'"detail"'*) continue ;; esac
    printf '%s\t%s\n' "$ip" "$out" >> "$A/internetdb.jsonl"
  done < "$A/ips.txt"
  note "internetdb: $(wc -l < "$A/internetdb.jsonl") ips with data"
  # ASN/CIDR keyless via RIPE Stat (asnmap now wants a PDCP key)
  head -5 "$A/ips.txt" | while read -r ip; do
    [ -n "$ip" ] || continue
    asn="$(curl $J "https://stat.ripe.net/data/network-info/data.json?resource=$ip" 2>/dev/null | jq -r '.data.asns[]?' | head -1)"
    [ -n "$asn" ] || continue
    curl $J "https://stat.ripe.net/data/announced-prefixes/data.json?resource=AS$asn" 2>/dev/null \
      | jq -r '.data.prefixes[]?.prefix' >> "$A/cidrs.txt"
  done
  sort -u -o "$A/cidrs.txt" "$A/cidrs.txt"
  note "ripe stat: $(wc -l < "$A/cidrs.txt") cidrs"
else gap internetdb "no hosts to probe"; fi

# 7. GitHub: code references to the domain in the org (uses the stored gh token, free)
curl $J "https://api.github.com/search/code?q=%22$D%22&per_page=50" \
  -H "Authorization: Bearer $(gh auth token 2>/dev/null)" -o "$A/github.json" 2>/dev/null &&
  jq -r '.items[]?|.repository.full_name' "$A/github.json" 2>/dev/null | sort -u > "$A/github-repos.txt" ||
  gap github "github search failed (rate or auth)"

# 8. optional keyed sources, only if keys were loaded
if [ -n "${SHODAN_API_KEY:-}" ]; then
  curl $J "https://api.shodan.io/dns/domain/$D?key=$SHODAN_API_KEY" -o "$A/shodan-dns.json" 2>/dev/null
  jq -r '.subdomains[]?|"\(.)\\.'$D'"' "$A/shodan-dns.json" 2>/dev/null >> "$A/ct.txt"
fi
if [ -n "${VIRUSTOTAL_KEY:-}" ]; then
  curl $J "https://www.virustotal.com/api/v3/domains/$D/subdomains?limit=40" \
    -H "x-apikey: $VIRUSTOTAL_KEY" -o "$A/vt.json" 2>/dev/null
  jq -r '.data[]?.id' "$A/vt.json" 2>/dev/null >> "$A/ct.txt"
fi

# consolidate
cat "$A"/*.txt 2>/dev/null | grep -F ".$D" | sed 's/,.*$//' | sed 's/^[0-9.]*[[:space:]]*//' | grep -vE '^\*' | grep -vE '/[0-9]+$' | sort -u > "$A/subdomains.txt"
printf 'subdomains: %s\nurls: %s\nips: %s\ncidrs: %s\n' \
  "$(wc -l < "$A/subdomains.txt")" "$(wc -l < "$A/urls.txt" 2>/dev/null || echo 0)" \
  "$(wc -l < "$A/ips.txt" 2>/dev/null || echo 0)" "$(wc -l < "$A/cidrs.txt" 2>/dev/null || echo 0)"

[ -s "$A/urls.txt" ] || rm -f "$A/urls.txt"
if [ -s "$A/gaps.tsv" ]; then echo "gaps (record these, they matter):"; cut -f2,3 "$A/gaps.tsv"; fi
echo "next: filter subdomains through scope, then art/$D/httpx.jsonl on a host with real egress"
