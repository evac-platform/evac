# Post-field-correction discovery candidate — 2026-09-06

## Result

Elevation broker 1.3.2 completed the WIM servicing and save path for the
candidate containing the storage and discovery corrections from the second
physical pass. The published artifact is:

- path: `dist/WinPE-Recovery.wim`
- SHA-256: `ea43787a38ef889208487b3c8c146c485eb50bba345674191e094935eedbfbbd`
- plan ID: `2376e966-626a-4694-b9fd-c512ba0f97d5`
- source SHA-256: `fbcbdb1c6651ab3a69384e9d4f95f2c02321318603849453b252e21e827c8197`
- build profile: `winpe-recovery-amd64-26100` version `1.0.0`
- provenance schema: `1.3`

The provenance records commit
`f8664c0be6d2440b713bcad9f6f86c3d31559849` and a dirty source tree. The
candidate is therefore a qualification artifact, not a reproducible release.

## Offline qualification

The checksum sidecar, provenance manifest, build profile, source hash, and
output hash passed the repository's read-only cryptographic checks. Broker
1.3.2 also reported WIM index 1 successfully.

An isolated copy was mounted through broker 1.3.2 and inspected without
modifying the published WIM:

- all 77 runtime-payload entries existed and matched their recorded SHA-256;
- the embedded `build-provenance.json` existed;
- `Windows/System32/startnet.cmd` initializes WinPE and launches
  `RecoveryPlatform/launcher/Start-Recovery.ps1` through Windows PowerShell;
- all 12 required neutral and `en-US` WMI, NetFX, Scripting, PowerShell,
  DismCmdlets, and StorageWMI packages were installed at version
  `10.0.26100.1`;
- the validation mount was discarded successfully, and the broker subsequently
  reported no mounted images.

The standard artifact verifier initially reported a false `OutputImageIndex`
failure in the non-elevated host because its DISM provider requires elevation.
The verifier now distinguishes unavailable metadata inspection from an inspected
WIM that lacks the recorded index: its complete cryptographic result is valid,
with `OutputImageIndex` explicitly non-required and unavailable. Broker 1.3.2's
successful `Get-WimInfo` result supplies the image-index evidence for this
qualification run. The focused build-validation suite passed all 28 tests.

## Remaining qualification

Boot this exact hash on the physical discovery system and repeat the runbook.
The pass must confirm the corrected same-model removable-device identities,
detailed storage rendering, and diagnostic-shell workflow. No claim of physical
boot success applies to this candidate yet.

## TUI-shell follow-up finding

The later `WinPE-Recovery-TuiShells.wim` physical run proved that production TUI
state, rendering, keyboard navigation, separate PowerShell/CMD launches, and
intentional `Q` exit all work. Its `TuiFoundation` failure was a self-test false
negative: the check still required exactly 10 pages after production added the
two shell pages and reached 12.

Runtime qualification now calls `Test-RecoveryTuiFoundation`, which uses the
same `New-RecoveryTuiState` and `Format-RecoveryTuiScreen` functions as the
production host. It validates required page identities and renderer invariants
without clearing the console or reading a key. Failed qualification checks now
retain structured exception, fully qualified error ID, category, source
position, stack trace, script stack, and recursive inner-exception evidence.

The complete source unit suite passed 352 tests after this correction. This is
source validation only; a distinct rebuilt WIM must still repeat the physical
runtime qualification before the false negative is considered field-closed.
