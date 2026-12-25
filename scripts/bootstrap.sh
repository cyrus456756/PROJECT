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
# keep the Go build/module caches off the small root disk
export GOCACHE="${GOCACHE:-/tmp/opencode/gocache}"
export GOTMPDIR="${GOTMPDIR:-/tmp/opencode}"
export PIPX_DEFAULT_PYTHON="${PIPX_DEFAULT_PYTHON:-/usr/bin/python3.12}"
mkdir -p "$GOCACHE" "$GOTMPDIR"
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

pkg_bin() {  # package name -> a binary that proves it is installed
  case "$1" in
    python3-pip) echo pip3 ;; build-essential) echo gcc ;; libpcap-dev|libssl-dev|zlib1g-dev) echo "dpkg:$1" ;;
    dnsutils) echo dig ;; snmp) echo snmpwalk ;; snmp-mibs-downloader) echo download-mibs ;;
    nfs-common) echo mount.nfs ;; samba-common-bin) echo smbclient ;; ldap-utils) echo ldapsearch ;;
    redis-tools) echo redis-cli ;; krb5-user) echo kinit ;; p7zip-full) echo 7z ;; imagemagick) echo convert ;;
    wireguard-tools) echo wg ;; openssh-client) echo ssh ;; *) echo "$1" ;;
  esac
}

pkg_present() {
  local probe; probe="$(pkg_bin "$1")"
  case "$probe" in
    dpkg:*) dpkg -s "${probe#dpkg:}" >/dev/null 2>&1 ;;
    *) command -v "$probe" >/dev/null 2>&1 ;;
  esac
}

need_apt() {  # need_apt <pkg...> — per package, so one missing name cannot sink the rest
  local b
  for b in "$@"; do
    pkg_present "$b" && continue
    if [ "$MODE" = check ]; then MISSING+=("apt:$b"); continue; fi
    run sudo -n apt-get install -y "$b"
  done
}

need_gem() {  # need_gem <bin> <gem>
  local bin="$1" gem="$2"
  command -v "$bin" >/dev/null && return 0
  if [ "$MODE" = check ]; then MISSING+=("gem:$gem"); return 0; fi
  run gem install --no-document "$gem"
}

need_git() {  # need_git <bin> <owner/repo> [entry.py] — GitHub-only python tool, own venv
  local bin="$1" repo="$2" entry="${3:-}"
  command -v "$bin" >/dev/null && return 0
  if [ "$MODE" = check ]; then MISSING+=("git:$repo"); return 0; fi
  local d="$HOME/tools/$(basename "$repo" .git)"
  mkdir -p "$HOME/tools"
  if [ -d "$d/.git" ]; then run git -C "$d" pull --ff-only -q || true
  else run git clone --depth 1 "https://github.com/$repo" "$d" || return 1; fi
  local py=python3
  if [ -f "$d/requirements.txt" ]; then
    if python3 -m venv "$d/.venv" >>"$LOG" 2>&1 &&
       "$d/.venv/bin/pip" install -q -r "$d/requirements.txt" >>"$LOG" 2>&1; then
      py="$d/.venv/bin/python"
    fi
  fi
  # proper packaging: install into the venv and link the console script
  if [ -f "$d/pyproject.toml" ] || [ -f "$d/setup.py" ]; then
    python3 -m venv "$d/.venv" >>"$LOG" 2>&1
    if "$d/.venv/bin/pip" install -q -e "$d" >>"$LOG" 2>&1 && [ -x "$d/.venv/bin/$bin" ]; then
      ln -sf "$d/.venv/bin/$bin" "$HOME/.local/bin/$bin"; say "  + $bin via git (venv)"; return 0
    fi
  fi
  [ -n "$entry" ] || entry="$(cd "$d" && ls "$bin.py" "$bin" 2>/dev/null | head -1)"
  if [ -n "$entry" ]; then
    printf '#!/bin/sh\nexec "%s" "%s/%s" "$@"\n' "$py" "$d" "$entry" > "$HOME/.local/bin/$bin"
    chmod +x "$HOME/.local/bin/$bin"
  fi
}

need_go() {  # need_go <path> <module[@version]>
  local bin="$1"; shift
  # check GOPATH explicitly: pip shims (httpx) shadow real binaries in PATH
  [ -x "$(go env GOPATH 2>/dev/null)/bin/$bin" ] && return 0
  # pip shims (httpx) shadow the real binary; require the Go build for those
  if [ "$bin" = httpx ]; then
    [ -x "$(go env GOPATH 2>/dev/null)/bin/httpx" ] && return 0
  else
    command -v "$bin" >/dev/null && return 0
  fi
  if [ "$MODE" = check ]; then MISSING+=("go:$bin"); return 0; fi
  run go install "$@"
}

need_pipx() {  # need_pipx <bin> <pkg> [probe-binary]
  local bin="$1" pkg="$2" probe="${3:-$1}"
  command -v "$probe" >/dev/null && return 0
  if [ "$MODE" = check ]; then MISSING+=("pipx:$pkg"); return 0; fi
  run pipx install "$pkg"
}

need_rel() {  # need_rel <bin> <github-repo> <asset-regex> — prebuilt binary, needs gh auth
  local bin="$1" repo="$2" pat="$3" inner="${4:-$1}"
  command -v "$bin" >/dev/null && return 0
  if [ "$MODE" = check ]; then MISSING+=("rel:$repo"); return 0; fi
  local tmp; tmp="$(mktemp -d)"
  if gh release download --repo "$repo" --pattern "$pat" --dir "$tmp" --clobber >>"$LOG" 2>&1; then
    local f; f="$(find "$tmp" -type f \( -name '*.tar.gz' -o -name '*.tgz' -o -name '*.zip' \) | head -1)"
    if [ -z "$f" ]; then
      # single raw binary asset
      local raw; raw="$(find "$tmp" -type f -name "$inner*" | head -1)"
      [ -n "$raw" ] && install -m755 "$raw" "$HOME/.local/bin/$bin" && say "  + $bin via release" && { rm -rf "$tmp"; return 0; }
    fi
    if [ -n "$f" ]; then
      case "$f" in
        *.zip) unzip -oq "$f" -d "$tmp/x" >>"$LOG" 2>&1 ;;
        *) tar xf "$f" -C "$tmp" >>"$LOG" 2>&1 ;;
      esac
      local got; got="$(find "$tmp" -type f -name "$inner*" | head -1)"
      [ -n "$got" ] && install -m755 "$got" "$HOME/.local/bin/$bin" && say "  + $bin via release"
    fi
  else
    say "  ! release download failed: $repo"
  fi
  rm -rf "$tmp"
}

need_gitlab() {  # need_gitlab <bin> <group/repo> [entry]
  local bin="$1" repo="$2" entry="${3:-$1}"
  command -v "$bin" >/dev/null && return 0
  if [ "$MODE" = check ]; then MISSING+=("gitlab:$repo"); return 0; fi
  local d="$HOME/tools/$(basename "$repo")"
  mkdir -p "$HOME/tools"
  run git clone --depth 1 "https://gitlab.com/$repo.git" "$d" || return 1
  [ -f "$d/$entry" ] && { printf '#!/bin/sh\nexec python3 "%s/%s" "$@"\n' "$d" "$entry" > "$HOME/.local/bin/$bin"; chmod +x "$HOME/.local/bin/$bin"; }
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
  need_rel trufflehog trufflesecurity/trufflehog "trufflehog_*_linux_amd64.tar.gz"
  need_pipx wafw00f wafw00f
  need_pipx holehe holehe
  need_pipx maigret maigret
  need_pipx cloud_enum "git+https://github.com/initstring/cloud_enum.git"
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
  need_git enum4linux-ng cddmp/enum4linux-ng enum4linux-ng.py
  need_git puredns d3mondev/puredns puredns
  need_pipx ldapdomaindump ldapdomaindump
  need_go windapsearch "github.com/ropnop/go-windapsearch/cmd/windapsearch@latest"
  need_pipx kube-hunter kube-hunter   # superseded by kube-bench below, kept for CVEs
  need_go kube-bench "github.com/aquasecurity/kube-bench@latest"
fi

if t 3; then
  say "== T3 web =="
  need_apt sqlmap hydra hashcat
  need_rel websocat vi/websocat "websocat.x86_64-unknown-linux-musl" websocat
  need_rel feroxbuster epi052/feroxbuster "x86_64-linux-feroxbuster.tar.gz"
  need_pipx dirsearch dirsearch
  need_pipx arjun arjun
  need_go dalfox "github.com/hahwul/dalfox/v2@latest"
  need_git ghauri r0oth3x49/ghauri ghauri.py
  need_git ssrfmap swisskyrepo/SSRFmap ssrfmap.py
  need_pipx commix commix
  need_pipx lfimap lfimap
  need_git sstimap vladko312/SSTImap sstimap.py
  need_git tplmap epinna/tplmap tplmap.py
  need_git jwt_tool ticarpi/jwt_tool jwt_tool.py
  need_pipx corsy corsy
  need_go subzy "github.com/PentestPad/subzy@latest"
  need_pipx graphw00f graphw00f
  need_pipx clairvoyance clairvoyance
  need_git smuggler defparam/smuggler smuggler.py
  need_git h2csmuggler BishopFox/h2cSmuggler h2csmuggler.py
  need_go kxss "github.com/Emoe/kxss@latest"
  need_git linkfinder GerbenJavado/LinkFinder linkfinder.py
  need_go jsluice "github.com/BishopFox/jsluice/cmd/jsluice@latest"
  need_rel kr assetnote/kiterunner "kiterunner_*_linux_amd64.tar.gz" kr
  need_gem wpscan wpscan
  need_git cmseek Tuhinshubhra/CMSeeK cmseek.py
  need_pipx droopescan droopescan
  need_git graphql-cop dolevf/graphql-cop graphql-cop.py
  command -v ysoserial >/dev/null || say "  ! ysoserial: fetch jar from https://github.com/frohoff/ysoserial/releases into ~/tools"
  command -v hashcat >/dev/null || say "  ! hashcat (jwt mode 16500): apt install hashcat"
fi

if t 4; then
  say "== T4 network/AD =="
  need_pipx nxc "git+https://github.com/Pennyw0rth/NetExec.git"
  need_pipx impacket impacket secretsdump.py
  need_apt krb5-user
  need_gem evil-winrm evil-winrm
  need_pipx certipy certipy-ad==5.0.4
  need_pipx bloodhound-python bloodhound
  need_pipx coercer coercer
  need_git petitpotam ly4k/PetitPotam petitpotam.py
  need_pipx adidnsdump adidnsdump
  command -v windapsearch >/dev/null || need_go windapsearch "github.com/ropnop/go-windapsearch/cmd/windapsearch@latest"
  need_git responder lgandx/Responder Responder.py
  need_pipx mitm6 mitm6
  need_go kerbrute "github.com/ropnop/kerbrute@latest"
  need_go chisel "github.com/jpillora/chisel@latest"
  need_rel ligolo-agent nicocha30/ligolo-ng "ligolo-ng_agent_*_linux_amd64.tar.gz" agent
  need_go socat "github.com/cyberark/socat@latest" 2>/dev/null || need_apt socat
  need_pipx sshuttle sshuttle
  for b in sharphound sharpgpoabuse sharpsccm powerupsql godpotato sigmapotato; do
    command -v "$b" >/dev/null || say "  ! windows-side: $b (fetch from releases into ~/tools/win)"
  done
fi

if t 5; then
  say "== T5 cloud =="
  need_pipx pacu pacu
  need_rel cloudfox BishopFox/cloudfox "cloudfox-linux-amd64.zip" cloudfox
  need_git enumerate-iam andresriancho/enumerate-iam enumerate-iam.py
  need_pipx scout scoutsuite scout
  need_pipx prowler prowler
  need_pipx roadrecon roadrecon
  if command -v pwsh >/dev/null 2>&1; then run pwsh -NoProfile -c "Install-Module AADInternals -Force -Scope CurrentUser" || true; else say "  ! aadinternals needs pwsh: sudo snap install powershell --classic"; fi
  need_pipx o365spray o365spray
  need_rel azurehound SpecterOps/AzureHound "AzureHound_v*_linux_amd64.zip" azurehound
  need_rel kubeaudit Shopify/kubeaudit "kubeaudit_*_linux_amd64.tar.gz"
  need_go peirates "github.com/inguardians/peirates/cmd/peirates@latest"
  command -v aws >/dev/null || say "  ! awscli: pipx install awscli"
  command -v az >/dev/null || say "  ! azure-cli: pipx install azure-cli (heavy)"
  command -v gcloud >/dev/null || say "  ! gcloud: https://cloud.google.com/sdk/docs/install"
fi

if t 6; then
  say "== T6 delivery =="
  say "  ! exploitdb/metasploit are not in Ubuntu repos: searchsploit below, msf via the Rapid7 installer"
  need_gitlab searchsploit exploit-database/exploitdb searchsploit
  need_pipx rsf routersploit rsf.py
  need_rel gophish gophish/gophish "gophish-v*linux-64bit.zip" gophish
  command -v msfvenom >/dev/null || say "  ! msfvenom from metasploit-framework"
  for b in donut pezor nimcrypt2 shellter evilginx gophish; do
    command -v "$b" >/dev/null || say "  ! $b: fetch from releases into ~/tools"
  done
  need_apt nim
fi

if t 7; then
  say "== T7 C2 =="
  command -v sliver >/dev/null || say "  ! sliver: curl -sSL https://sliver.sh/install | sudo bash (needs sudo)"
  need_git dnscat2 iagox86/dnscat2 client/dnscat2.rb
  need_rel rathole rathole-org/rathole "rathole-x86_64-unknown-linux-gnu.zip" rathole
  need_rel frpc fatedier/frp "frp_*_linux_amd64.tar.gz"
  need_rel gost ginuerzh/gost "gost_*_linux_amd64.tar.gz" gost
fi

if t 8; then
  say "== T8 post-ex =="
  need_pipx pypykatz pypykatz
  need_pipx donpapi donpapi dpp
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
