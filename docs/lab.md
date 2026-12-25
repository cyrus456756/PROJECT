# Detection lab — validate before delivery

The difference between "the implant worked on my box" and "the implant will work on theirs" is a
victim VM with the EDR actually on. Nothing leaves for a target until it has been run here.

## Build (one-off, ~1h)

- Windows 11 VM, Defender real-time **on**, no exclusions, Sysmon with the SwiftOnSecurity config
  shipping to a local Elastic/(or Wazuh) — full `Microsoft-Windows-Sysmon/Operational`.
- Ubuntu VM with `auditd` (execve, network, file-write rules) and `journald` forwarding.
- Snapshots before each test run. Roll back, never repair.
- Egress restricted to 443 + DNS to model a boring corporate proxy; a second snapshot with all
  egress blocked to prove the fallback chain.

## Validate

| Artifact | Pass condition |
|---|---|
| loader / packer | process start not flagged, parent chain sane |
| beacon | check-in survives 10 min, no re-eval, no Defender action |
| LOLBin chain (`mshta`, `wscript`, `rundll32`) | Sysmon shows the chain, no 4688 anomaly trigger |
| persistence | survives reboot, still quiet, kill date honoured |
| privesc | applied, and re-checked after a reboot |
| exfil | completes through the proxy; partial-failure resumes |

Atomic Red Team gives technique coverage (`Invoke-AtomicTest T1059.001`), CALDERA if the loop
should run itself. A technique that fires here and not there tells you what to change.

## Tooling

`atomic-red-team`, `caldera`, `sysmon` + SwiftOnSecurity config, `auditd`, `wazuh` (optional),
`velociraptor` for triage of what actually alerted.

## Rules

- Snapshots are mandatory. A lab you cannot roll back is a lab you stop using.
- Record per artifact: Defender verdict, Sysmon noise, time-to-detect. Anything above ~30s of
  process lifetime on a 60s beacon re-tunes the profile before it goes out.
- Keep the lab offline from the target. Testing against the target is not testing.
