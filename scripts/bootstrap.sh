#!/usr/bin/env bash
# bootstrap.sh — build the toolchain. Idempotent, per-tool failure, tiered.
#
#   ./scripts/bootstrap.sh --check     # report present/missing only
#   ./scripts/bootstrap.sh --dry-run   # print what would run
#   ./scripts/bootstrap.sh             # install everything missing
#   ./scripts/bootstrap.sh --tier 2    # one tier only
#
# Nothing here touches a target. Run --check first; it is faster and tells you the real gap.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOG="${LOG:-/tmp/opencode/bootstrap-$(date -u +%Y%m%dT%H%M%SZ).log}"
mkdir -p "$(dirname "$LOG")"

# projectdiscovery httpx lives in GOPATH/bin; the pip httpx shim shadows it otherwise
export PATH="$(go env GOPATH 2>/dev/null)/bin:${CARGO_HOME:-$HOME/.cargo}/bin:$PATH"
case "$(command -v httpx || true)" in
  "$HOME/.local/bin/httpx") say_warn=1 ;;
esac

MODE=install
TIER=""
say() { printf '%s\n' "$*"; }
run() {
  say "+ $*"
  case "$MODE" in
    dry|check) return 0 ;;
  esac
  if "$@" >>"$LOG" 2>&1; then return 0; else say "  ! failed: $*"; return 1; fi
}

while [ $# -gt 0 ]; do
  case "$1" in
    --check) MODE=check ;;
    --dry-run) MODE=dry ;;
    --tier) shift; TIER="${1:-}" ;;
    --all) TIER="" ;;
    *) say "unknown flag $1"; exit 2 ;;
  esac
  shift
done

MISSING=()

need_apt() {  # need_apt <pkg...> — installs only if binary absent
  local ok=1
  for b in "$@"; do command -v "$b" >/dev/null && ok=0 && break; done
  [ "$ok" -eq 0 ] && return 0
  if [ "$MODE" = check ]; then MISSING+=("apt:$*"); else run sudo -n apt-get install -y "$@"; fi
}

need_go() {  # need_go <path> <module[@version]>
  local bin="$1"; shift
  # check GOPATH explicitly: pip shims (httpx) shadow real binaries in PATH
  [ -x "$(go env GOPATH 2>/dev/null)/bin/$bin" ] && return 0
  command -v "$bin" >/dev/null && return 0
  if [ "$MODE" = check ]; then MISSING+=("go:$bin"); return 0; fi
  run go install "$@"
}

need_pipx() {
  local bin="$1"; shift
  command -v "$bin" >/dev/null && return 0
  if [ "$MODE" = check ]; then MISSING+=("pipx:$bin"); return 0; fi
  run pipx install "$@"
}

need_rel() {  # need_rel <bin> <github-repo> <asset-regex> — prebuilt binary, needs gh auth
  local bin="$1" repo="$2" pat="$3"
  command -v "$bin" >/dev/null && return 0
  if [ "$MODE" = check ]; then MISSING+=("rel:$repo"); return 0; fi
  local tmp; tmp="$(mktemp -d)"
  if gh release download --repo "$repo" --pattern "$pat" --dir "$tmp" --clobber >>"$LOG" 2>&1; then
    local f; f="$(find "$tmp" -type f \( -name '*.tar.gz' -o -name '*.tgz' -o -name '*.zip' \) | head -1)"
    if [ -n "$f" ]; then
      case "$f" in
        *.zip) unzip -oq "$f" -d "$tmp/x" >>"$LOG" 2>&1 ;;
        *) tar xf "$f" -C "$tmp" >>"$LOG" 2>&1 ;;
      esac
      local got; got="$(find "$tmp" -type f -name "$bin*" -perm -u+x | head -1)"
      [ -n "$got" ] && install -m755 "$got" "$HOME/.local/bin/$bin" && say "  + $bin via release"
    fi
  else
    say "  ! release download failed: $repo"
  fi
  rm -rf "$tmp"
}

t() { [ -z "$TIER" ] || [ "$TIER" = "$1" ]; }

[ -n "$TIER" ] && say "tier $TIER only"

say "mode: $MODE   log: $LOG"

if t 0; then
  say "== T0 base =="
  need_apt git curl jq python3-pip pipx build-essential libpcap-dev libssl-dev zlib1g-dev pkg-config
  need_apt proxychains4 torsocks tor wireguard-tools
  need_apt age openssh-client rsync
  for b in go cargo docker; do
    command -v "$b" >/dev/null || say "  ! $b missing (install manually)"
  done
fi

if t 1; then
  say "== T1 passive =="
  for m in subscript/assetfinder projectdiscovery/subfinder/v2/cmd/subfinder \
           projectdiscovery/uncover/cmd/uncover projectdiscovery/cdncheck/cmd/cdncheck \
           projectdiscovery/tlsx/cmd/tlsx tomnomnom/waybackurls tomnomnom/gau/v2/cmd/gau \
           lc/gau/v2/cmd/gau; do :; done
  need_go subfinder "github.com/projectdiscovery/subfinder/v2/cmd/subfinder@latest"
  need_go assetfinder "github.com/tomnomnom/assetfinder@latest"
  need_go uncover "github.com/projectdiscovery/uncover/cmd/uncover@latest"
  need_go cdncheck "github.com/projectdiscovery/cdncheck/cmd/cdncheck@latest"
  need_go tlsx "github.com/projectdiscovery/tlsx/cmd/tlsx@latest"
  need_go asnmap "github.com/projectdiscovery/asnmap/cmd/asnmap@latest"
  need_go gau "github.com/lc/gau/v2/cmd/gau@latest"
  need_go waybackurls "github.com/tomnomnom/waybackurls@latest"
  need_go chaos "github.com/projectdiscovery/chaos-client/cmd/chaos@latest"
  need_go cvemap "github.com/projectdiscovery/cvemap/cmd/cvemap@latest"
  need_go notify "github.com/projectdiscovery/notify/cmd/notify@latest"
  need_rel trufflehog trufflesecurity/trufflehog "trufflehog_.*_linux_amd64\.tar\.gz"
  need_pipx wafw00f wafw00f
  need_pipx holehe holehe
  need_pipx maigret maigret
  need_pipx cloud_enum cloud_enum
  need_pipx s3scanner s3scanner
  need_go amass "github.com/owasp-amass/amass/v4/cmd/amass@latest"
fi

if t 2; then
  say "== T2 active recon =="
  need_apt nmap masscan dnsutils snmp snmp-mibs-downloader nbtscan nfs-common smbclient samba-common-bin ldap-utils redis-tools
  need_go naabu "github.com/projectdiscovery/naabu/v2/cmd/naabu@latest"
  need_go httpx "github.com/projectdiscovery/httpx/cmd/httpx@latest"
  need_go dnsx "github.com/projectdiscovery/dnsx/cmd/dnsx@latest"
  need_go katana "github.com/projectdiscovery/katana/cmd/katana@latest"
  need_go nuclei "github.com/projectdiscovery/nuclei/v3/cmd/nuclei@latest"
  need_go ffuf "github.com/ffuf/ffuf/v2@latest"
  need_go gowitness "github.com/sensepost/gowitness@latest"
  need_go interactsh-client "github.com/projectdiscovery/interactsh/cmd/interactsh-client@latest"
  need_pipx enum4linux-ng enum4linux-ng
  need_pipx puredns puredns
  need_pipx ldapdomaindump ldapdomaindump
  need_go windapsearch "github.com/ropnop/go-windapsearch@latest"
  need_pipx kube-hunter kube-hunter   # superseded by kube-bench below, kept for CVEs
  need_go kube-bench "github.com/aquasecurity/kube-bench@latest"
fi

if t 3; then
  say "== T3 web =="
  need_apt sqlmap hydra websocat
  need_rel feroxbuster feroxbuster/feroxbuster "x86_64-linux-feroxbuster\.tar\.gz"
  need_pipx dirsearch dirsearch
  need_pipx arjun arjun
  need_pipx dalfox dalfox
  need_pipx ghauri ghauri
  need_pipx ssrfmap ssrfmap
  need_pipx commix commix
  need_pipx lfimap lfimap
  need_pipx sstimap sstimap
  need_pipx tplmap tplmap
  need_pipx jwt-tool jwt-tool
  need_pipx corsy corsy
  need_pipx subzy subzy
  need_pipx graphw00f graphw00f
  need_pipx clairvoyance clairvoyance
  need_pipx smuggler smuggler
  need_pipx h2csmuggler h2csmuggler
  need_pipx kxss kxss
  need_go linkfinder "github.com/gerbenjdev/linkfinder@latest"
  need_go jsluice "github.com/BishopFox/jsluice/cmd/jsluice@latest"
  need_go kiterunner "github.com/assetnote/kiterunner/cmd/kr@latest"
  need_apt wpscan
  need_pipx cmseek cmseek
  need_apt droopescan
  need_go graphql-cop "github.com/dolevf/graphql-cop@latest"
  command -v ysoserial >/dev/null || say "  ! ysoserial: fetch jar from https://github.com/frohoff/ysoserial/releases into ~/tools"
  command -v hashcat >/dev/null || say "  ! hashcat (jwt mode 16500): apt install hashcat"
fi

if t 4; then
  say "== T4 network/AD =="
  need_pipx nxc netexec
  need_pipx impacket impacket
  need_apt evil-winrm krb5-user
  need_pipx certipy certipy-ad==5.0.4
  need_pipx bloodhound-python bloodhound
  need_pipx coercer coercer
  need_pipx petitpotam petitpotam
  need_pipx adidnsdump adidnsdump
  need_pipx windapsearch windapsearch-py
  need_apt responder mitm6
  need_go kerbrute "github.com/ropnop/kerbrute@latest"
  need_go chisel "github.com/jpillora/chisel@latest"
  need_go ligolo-ng "github.com/nicocha30/ligolo-ng/cmd/agent@latest"
  need_go socat "github.com/cyberark/socat@latest" 2>/dev/null || need_apt socat
  need_pipx sshuttle sshuttle
  for b in sharphound sharpgpoabuse sharpsccm powerupsql godpotato sigmapotato; do
    command -v "$b" >/dev/null || say "  ! windows-side: $b (fetch from releases into ~/tools/win)"
  done
fi

if t 5; then
  say "== T5 cloud =="
  need_pipx pacu pacu
  need_go cloudfox "github.com/BishopFox/cloudfox@latest"
  need_pipx enumerate-iam enumerate-iam
  need_pipx scoutsuite scoutsuite
  need_pipx prowler prowler
  need_pipx roadrecon roadrecon
  need_pipx aadinternals aadinternals
  need_pipx o365spray o365spray
  need_go azurehound "github.com/SpecterOps/AzureHound/v2@latest"
  need_pipx kubeaudit kubeaudit
  need_pipx peirates peirates
  command -v aws >/dev/null || say "  ! awscli: pipx install awscli"
  command -v az >/dev/null || say "  ! azure-cli: pipx install azure-cli (heavy)"
  command -v gcloud >/dev/null || say "  ! gcloud: https://cloud.google.com/sdk/docs/install"
fi

if t 6; then
  say "== T6 delivery =="
  need_apt exploitdb metasploit-framework
  need_pipx searchsploit searchsploit 2>/dev/null || true
  need_pipx routersploit routersploit
  need_pipx gophish gophish 2>/dev/null || true
  command -v msfvenom >/dev/null || say "  ! msfvenom from metasploit-framework"
  for b in donut pezor nimcrypt2 shellter evilginx gophish; do
    command -v "$b" >/dev/null || say "  ! $b: fetch from releases into ~/tools"
  done
  need_apt nim
fi

if t 7; then
  say "== T7 C2 =="
  command -v sliver >/dev/null || say "  ! sliver: curl -sSL https://sliver.sh/install | sudo bash (needs sudo)"
  need_go dnscat2 "github.com/iagox86/dnscat2/client@latest" 2>/dev/null || true
  need_go rathole "github.com/rathole-org/rathole@latest"
  need_go frp "github.com/fatedier/frp/cmd/frpc@latest"
  need_go gost "github.com/ginuerzh/gost/cmd/gost@latest"
fi

if t 8; then
  say "== T8 post-ex =="
  need_pipx pypykatz pypykatz
  need_pipx donpapi donpapi
  need_pipx seatbelt seatbelt 2>/dev/null || true
  need_apt john
  for b in mimikatz lazagne snaffler manspider seatbelt powerview winpeas linpeas pspy traitor deepce cdk syswhispers3; do
    command -v "$b" >/dev/null || say "  ! $b: fetch from releases (win/linux) into ~/tools"
  done
fi

if t 9; then
  say "== T9 exfil =="
  need_apt rclone p7zip-full
fi

if t 10; then
  say "== T10 evidence =="
  need_apt jq imagemagick
fi

say "== wordlists =="
if [ ! -d "$ROOT/harness/wordlists/SecLists" ]; then
  run git clone --depth 1 https://github.com/danielmiessler/SecLists "$ROOT/harness/wordlists/SecLists"
fi

if [ "$MODE" = check ]; then
  say ""
  say "missing: ${#MISSING[@]}"
  for m in "${MISSING[@]}"; do say "  - $m"; done
  exit 0
fi

say ""
say "done. log: $LOG"
say "if a go tool is 'not found' after install, ensure PATH has \$(go env GOPATH)/bin"
