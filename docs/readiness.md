# Readiness

`./scripts/bootstrap.sh --check` → **0 missing**. Re-run it any time; it is the source of truth.

## Installed and probed working (spot-check)

nmap 7.94, httpx, nuclei 1.8.4, subfinder, ffuf, dnsx, naabu, katana, tlsx, uncover, asnmap,
cdncheck, chaos, cvemap, notify, interactsh-client, gowitness, kube-bench, windapsearch, amass,
gau, waybackurls, trufflehog, wafw00f, holehe, maigret, cloud_enum, s3scanner, sqlmap, hydra,
dirsearch, arjun, dalfox, ghauri, ssrfmap, commix, lfimap, sstimap, tplmap, jwt_tool, corsy,
subzy, graphw00f, clairvoyance, smuggler, h2csmuggler, kxss, linkfinder, jsluice, kr, feroxbuster,
wpscan, droopescan, cmseek, graphql-cop, nxc, impacket, evil-winrm, certipy-ad (pinned),
bloodhound-python, coercer, petitpotam, adidnsdump, kerbrute, mitm6, responder, chisel, ligolo-ng,
pacu, cloudfox, enumerate-iam, scoutsuite, prowler, roadrecon, o365spray, azurehound, kubeaudit,
peirates, exploitdb/searchsploit, routersploit, gophish, nim, pypykatz, donpapi, john, rclone, 7z,
jq, interactsh, proxychains4, tor, wireguard-tools, age, SecLists.

## Manual, by design

- `metasploit-framework` — Rapid7 installer, ~1.5 GB. Installer command in `tools.md`.
- `aadinternals` — needs PowerShell (`snap install powershell`), then `Install-Module`.
- Windows-side binaries (`mimikatz`, `rubeus`, `sharphound`, `seatbelt`, `winpeas`, potatoes,
  `ysoserial` jar) live in `~/tools/win` and are copied to the target, not executed here.

## API keys still needed (degraded without)

`SHODAN_API_KEY`, `CENSYS_ID`/`CENSYS_SECRET`, `VIRUSTOTAL_KEY` at minimum; FOFA/Quake/Netlas/
SecurityTrails/DeHashed for depth. Put them in `harness/keys.env` (gitignored), then
`set -a; . harness/keys.env; set +a`.

## Disk

32 GB root, and it was at 99% mid-install. Controls now in place:

- `GOCACHE` and `GOTMPDIR` redirect to `/tmp/opencode` (44 GB volume) for every harness run.
- `./scripts/space.sh` (also `make space`) clears build cache, pip cache, apt archives, and drops
  the Go module cache when free space falls under 2 GB.
- Docker images and seccomp junk are not present; nothing large is installed after this point.

Current: see `make space` output. Keep ≥2 GB free before adding metasploit.

## Verified end to end

`bash tests/smoke.sh` → SMOKE OK (gates refuse, digest tamper kills a PASS, foothold cap, budget
ceiling). `scripts/preflight.sh` against a live host → PREFLIGHT OK including interactsh
registration. `h.sh` produced a hashed artifact for both nmap and httpx runs.

## Known limits of this box

Egress is filtered to GitHub/PyPI/npm-style hosts; arbitrary target ports are blocked. Use the
Tier 0 VPS for real engagements — this machine is the control plane, not the attack origin.
