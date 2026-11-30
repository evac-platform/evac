# Scout 1.1.1.1: destination-local capture records

## Change and evidence boundary

The operator's 1.1.1 capture reached verification but retained only its VHDX,
plan and source-protection record. The older path saved read-back only after a
second full-file hashing pass, and had no separate persistent capture journal.
No interruption stage or completed source restoration can be inferred for that
existing capture. Reported structural checks do not establish source-byte
equivalence or Windows bootability; see the
[operator update](2026-11-29-operator-status.md).

Version 1.1.1.1 on `feature/vhdx` adds:

- `capture-events.jsonl` beside the VHDX on the selected destination: UTC,
  operation/build identity, stage starts/completions/errors and capture/read-back
  progress at most every 15 seconds. Each entry is flushed to disk. File hashing
  has start/end events, with its completed SHA-256 recorded.
- `<disk filename>.verification.json` after validated read-back, before hashing.
- `source-restoration.json` for attempted source restorations, including errors.
- A failed-stage field in `failure.json`, and publication events across the
  staging-to-final folder rename.

Journal creation is required before source mutations. Later journal failures
warn without preventing source restoration. Writes check the selected
destination identity and reject redirected journal paths. Existing verification
and publication gates remain. A reset or destination loss can still leave
incomplete evidence. This change cannot recover missing historical results.

## Source and tests

- Build source: clean isolated checkout
  `77f6465bd17ce6f81f6cd16f608d8d890adef9cb`.
- Runtime/provenance version: `1.1.1.1`; ADK source WIM unchanged.
- Windows PowerShell 5.1 capture regression: **68 passed**, no failures/skips.
  Includes journal retention, verification-before-hash, hashing failure,
  initialization failure before mutation, restoration despite journal failure,
  failed verification stage and heartbeat throttling. Storage/native capture is
  mocked; journal file writes are exercised on temporary test storage.
- Build-validation suite: **31 passed**, no failures/skips, including artifact
  identity support for the user-requested four-component minor build number.
- PowerShell syntax passed. Repository policy had no findings outside ignored
  `work/` and `dist/`. No push was performed and no full-suite run is claimed.

## Artifacts

- `EVAC-Scout-1.1.1.1.wim`: 680,255,293 bytes;
  SHA-256 `928d17caf91e57d33fdb96f515313b227ae12e520df51abf50c1fb9be228b34f`.
- `EVAC-Scout-1.1.1.1.iso`: 738,609,152 bytes;
  SHA-256 `1c8b35a0a8f6379cc176b4a5db02b97f1410ae29824fcaa93752f8b30516ebef`.

All **16 artifact checks passed**, including the WIM checksum, provenance,
four-component build identity and payload manifest.

## VM observation and qualification limits

The exact ISO was attached to `EVAC-Scout-Qualification`; `Start-VMFromDvd`
completed with 60 attempts and 34 accepted Space keystrokes. The EVAC main menu
was observed. The guest's `PEBootType` was not obtained; the console-input
limitation from the preceding builds remains unresolved. This is a startup
observation, not full optical-source qualification or a native capture test.
The VM was stopped afterward and its disks were preserved.

Actual laptop capture, source restoration and captured-Windows boot remain
unqualified on this build. Prior verified media and the stable Ventoy ISO are
preserved; promotion and replacement retention remain gated on qualification.

## Delivery

The ISO-only copy at
`\\TRUENAS\home-server\EVAC Test Builds\EVAC-Scout-1.1.1.1.iso` was SHA-256
verified against the built ISO above. Ventoy was disconnected; no USB copy was
made and disconnected delivery is not a pending task. Existing captures and
prior verified media were preserved. Next full build is 1.1.2; next minor
revision is 1.1.1.2.
