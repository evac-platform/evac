# Field-qualification candidate — 2026-09-06

## Candidate identity

This is a new side-by-side candidate. The two earlier WIMs were not replaced.

- WIM: `dist/WinPE-Recovery-FieldQualification.wim`
- SHA-256: `400b161b14e6f7966ebd973482a8a127d438051af159706565523a9303f711c3`
- size: 501,939,824 bytes
- build plan: `0e96ef5f-c3c5-4316-8d15-a73172d3a80e`
- source commit: `c2a554f4c90b73150bfab5739b5d5d361c5d2279`
- source tree: clean; zero modified tracked paths and zero untracked paths
- source ADK WIM SHA-256: `fbcbdb1c6651ab3a69384e9d4f95f2c02321318603849453b252e21e827c8197`
- build profile: `winpe-recovery-amd64-26100` version `1.0.0`
- WinPE image version: `10.0.26100.1`
- provenance schema: `1.3`
- elevation broker: `1.3.2`

## Offline qualification

The repository artifact verifier passed all required checks. Its WIM metadata
check was explicitly non-required and unavailable in the non-elevated host;
broker `Get-WimInfo` independently confirmed index 1 and
`Microsoft Windows PE (amd64)`.

An isolated read-only verification copy was mounted through the broker:

- all 80 runtime payload files existed and matched their recorded SHA-256;
- all 12 neutral and `en-US` WMI, NetFX, Scripting, PowerShell, DismCmdlets,
  and StorageWMI package rows were installed;
- `startnet.cmd` matched the expected 322 bytes exactly;
- the embedded identity recorded the clean source commit and full
  `10.0.26100.1` WinPE version;
- the TUI foundation, central time provider, and guarded driver-loading module
  were present;
- the verification mount was discarded and no mounted WIM remained.

The complete test suite passed under both PowerShell 7 and Windows PowerShell
5.1: 371 passed, 0 failed, 0 skipped in each host. After the final default-path
compatibility correction, the focused build suite passed 64 of 64 tests,
including 11 of 11 build-profile tests.

## Corrections represented by this candidate

This build contains the production TUI foundation qualification, structured
error diagnostics, central trusted-time assessment and offline timezone
context, explicit network capability states, bootstrap module states,
read-only diagnostics and driver inventory, guarded top-level INF loading,
read-only BitLocker assessment, `IsEligibleForGuardedMutation` terminology,
tracked and untracked source-tree provenance, canonical Windows/WinPE version
reporting, and separated analytics command/capability state.

These corrections are unit- and image-qualified. Physical boot behavior is not
closed until the exact candidate hash below completes the discovery-only pass.

## Exact physical qualification procedure

1. Copy this WIM and its `.sha256` sidecar to the Ventoy data partition under
   the same distinct filename. Do not rename or replace either earlier WIM.
2. On the copied file, run `Get-FileHash -Algorithm SHA256` and require the exact
   candidate hash before boot.
3. Boot the disposable AMD64 laptop through its one-time UEFI menu and select
   `WinPE-Recovery-FieldQualification.wim`. Do not change Secure Boot policy.
4. Confirm the TUI opens. Visit Home, Storage Inventory, Drivers, Diagnostics,
   Networking, Tools, and Dump Analytics. Record any visible warning verbatim.
5. From Tools, open Diagnostic PowerShell, type `exit`, and confirm the same TUI
   selection returns. Repeat for Command Prompt. Press `Q` only after evidence
   collection and confirm it returns to the retained PowerShell fallback.
6. On Storage Inventory, confirm the internal disk and every connected USB disk
   appear separately, including same-model SanDisk devices, with stable IDs,
   partitions, access paths, filesystem/health/free-space details, and blockers.
7. On Drivers, inspect inventory only. Do not load a driver during the baseline
   pass. If a missing storage or network device makes a driver-load test
   necessary, use only a reviewed vendor directory containing top-level INFs;
   retain the simulation and exact confirmation evidence separately.
8. On Dump Analytics, refresh destinations, choose the separately identifiable
   already-formatted external evidence device, and run the dump. No formatting,
   unlocking, capture, apply, layout, deployment, boot repair, BCD, or repository
   mutation is authorized.

If the TUI is unavailable, use the retained PowerShell process:

```powershell
$platformRoot = Join-Path $env:SystemDrive 'RecoveryPlatform'
. (Join-Path $platformRoot 'launcher\Start-Recovery.ps1') -NoTui
$analyticsScript = Join-Path $PlatformContext.PlatformRoot `
    'src\Qualification\Invoke-RecoveryAnalyticsDump.ps1'
& $analyticsScript -PlatformContext $PlatformContext `
    -EvidenceDirectory 'E:\RecoveryEvidence'
```

Replace `E:\RecoveryEvidence` only with an explicitly selected path on the
discovered external evidence device. The collector rejects an unmapped local
path and never selects a destination automatically.

## Evidence to return

Return the complete, unedited files written by the analytics workflow:

- `recovery-analytics-*.json` and `recovery-analytics-*.txt`;
- `discovery-qualification-*.json` and
  `discovery-qualification-*.txt` referenced by the analytics result;
- the WinPE recovery log directory, if present on the evidence device;
- photographs or screenshots of warnings that are not represented in the JSON.

The evidence must show the candidate Git commit and clean source status; full
local/UTC time, timezone, offset, DST, source, confidence, trust and warnings;
TuiFoundation; Networking, Drivers, and Diagnostics module/capability states;
BitLocker state for each Windows candidate; canonical Windows version;
all disk and partition stable identities; and all structured phase errors.
Also report the physical model and capacity of the internal disk, Ventoy disk,
and evidence disk, plus which device was missing if inventory is incomplete.
Do not send recovery keys, credentials, personal files, or unrelated transcripts.

## Remaining boundary

No destructive laptop operation has been performed or authorized. Capture,
deployment, layout, boot repair, driver loading, and any BitLocker remediation
remain unqualified on physical hardware unless separately and explicitly
authorized after reviewing this discovery evidence.
