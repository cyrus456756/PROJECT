# Stack — corrected

The original list had formatting casualties and dead tools. Corrections below; `harness/tools.md`
holds the actual invocations.

## Corrections that change behaviour

| Was | Now |
|---|---|
| CrackMapExec and `nxc` both listed | `nxc` only — CME is legacy |
| bloodhound-python assumed CE-compatible | legacy-oriented; use `nxc bloodhound` or a CE-version-matched SharpHound |
| `certipy` unpinned | `certipy-ad==5.0.4` pinned, `find -vulnerable` first |
| responder + mitm6 both on LLMNR | pick one per run; they fight |
| `-fs 0` in the ffuf vhost example | measured baseline size |
| Cobalt Strike ≈$5,900 flat | ~$5,860 **per operator**, so 3–4× for a multi-agent run |
| "aquatone" for screenshots | gowitness |
| XSStrike, kadimus, subjack, Watson, modlishka, muraena, MSOLSpray, pmapper, changeme, CredMaster | dead or decaying; replacements in tools.md |
| TokenTactics | archived → AADInternals / GraphRunner |
| Nimcrypt | → Nimcrypt2 |
| kube-hunter | → kube-bench / kubescape for posture |

## Missing and now added

**T6 delivery** (the section that decides 2026 external work): ClickFix / fake-CAPTCHA, device-code
phishing, OAuth consent phishing, Teams external federation abuse, QR phishing. Device-code and
consent flows sidestep both MFA and the cookie-transplant problem.

**T4 AD paths that actually close engagements**: SharpGPOAbuse, SharpSCCM, PowerUpSQL, adidnsdump,
PrintNightmare, GodPotato/SigmaPotato/RoguePotato (version-matched), Exchange (MailSniper,
ProxyShell chains).

**T7 C2**: AdaptixC2 alongside Sliver/Havoc/Mythic — maintained, modular, between Havoc and Mythic
on effort.

**T1 glue**: uncover, tlsx, cdncheck, notify, cvemap. `notify` is what turns OOB polling into a
push instead of a memory test.

**T0**: `age`/`sops` for the harness's own credential store, NTP sync (Kerberos dies silently on
clock skew and the agent blames the target).

## Reframed

- Residential proxies matter less than the doc implies: JA3/JA4 and HTTP/2 fingerprint mismatch
  get you blocked first regardless of IP. `curl_cffi` impersonation sits next to the proxy row.
- "TUI is the constraint" → the constraint is **parseable, verifiable feedback**. A clean exit
  code beats a clean-looking UI.
- Device-bound MFA is the modal enterprise case, not an edge case. It belongs in scope selection.

## Added tiers beyond the original ten

| Tier | Purpose |
|---|---|
| `S4B` research | patch diffing, source audit, fuzzing — find it, not just fetch it |
| dev | version-matched build containers, pwntools/checksec/ROP, mingw cross-compiles, retargeting |
| plumbing | TTY upgrade, egress test, staged beacon with protocol fallback |
| detection | local victim lab: Defender + Sysmon, auditd, Atomic Red Team — validate before delivery |
| redundancy | independent second foothold, kill dates, watchdog |

See `playbook-patchdiff.md` for the find→fire loop and `lab.md` for detection validation.
