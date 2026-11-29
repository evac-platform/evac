# Used-space offline VHDX option - 2026-11-29 test media

## Candidate and source checks

- Source commit: `4a8c950fcc359c98cd39e74596381aac0e51fa38`.
- Built from a separate, clean checkout at that commit; provenance records
  `SourceTreeDirty=false`. Concurrent Builder/WLAN edits in the main checkout
  were not included.
- Windows PowerShell 5.1 full suite: 1,179 passed, zero failures, skipped tests
  or failed containers. The focused capture/TUI/allocation suite passed 47.
- Repository validation and PowerShell syntax validation passed.
- WIM artifact verification: `IsValid=true`, all 16 checks passed.
- Same local ADK source WIM and optional portable Chromium bundle as the
  November 28 media; no WLAN bundle was added. Source WIM unchanged.

| Artifact | SHA-256 |
| --- | --- |
| `EVAC-Scout-1.1.0-20261129.wim` | `59b63ad23a9cbe664fd1b09737db1870fe2b924d9b09795c467389558bd99b0b` |
| `EVAC-Scout-1.1.0-20261129.iso` | `d00b32e6c829904794ed13999de0fa0af66445cc695b8ae85e76b4f6c04e203b` |

## New option

Capture > Capture Whole Disks to VHDX > capture mode **3: Used space - take disk
offline (test)** selects `UsedSpaceOffline`. Source/repository selection and the
single affirmative review remain. The reviewed sequence locks bound filesystem
volumes, reads the allocation map through those handles, requires the reviewed
map digest, takes the source disk offline, then closes the locks. The disk must
remain offline during copying and full sparse logical-byte/SHA-256 comparison.
The read-only disk attribute is not requested. A lock/map/offline failure stops
before copying; original disk flags restore on all exit paths. Actual source
protection is retained in `source-protection.json` and failure records.

## VM observation and qualification limit

The exact ISO was attached to `EVAC-Scout-Qualification` and started with
`Start-VMFromDvd` (60 key attempts, 28 accepted). EVAC Prime initialized and the
six-entry main menu was observed. Screenshots remain under ignored `work/`.

Injected text and key commands did not reach the interactive console. A normal
VM connection was also unavailable to the current desktop account. Consequently
`PEBootType` could not be queried and the planned native capture rehearsal did
not execute. Menu visibility is recorded as an observation, not proof of the
optical boot source or successful capture. No full capture, restore or captured-
Windows boot is qualified on this build. Laptop testing remains required.

Two new disposable RAW fixture VHDXs were created for that rehearsal at SCSI
0:3 (512 MiB source) and 0:4 (2 GiB destination). Neither was initialized by the
unexecuted guest script. The VM was stopped and both fixtures detached; its
original two attached disks were preserved. Marked fixture files, guest script,
source snapshot and logs remain under ignored work/broker locations.

## Test delivery

Both ISO copies were compared to the built ISO's SHA-256 above:

- `\\TRUENAS\home-server\EVAC Test Builds\EVAC-Scout-1.1.0-20261129.iso`.
- Ventoy `/WinPE/EVAC-Scout-1.1.0-20261129.iso`, on the identity-verified SanDisk
  drive (serial `03046424112125063741`), at `E:` on the build host.

This is experimental test delivery. The prior verified server-root ISO and
Ventoy stable `/WinPE/winpe-revocery-platform.iso` were preserved; no new Ventoy
alias was added. Promotion/retention remains gated on replacement qualification.
The operator manually deleted the failed laptop capture folder after inspection;
its small diagnostic records/findings remain retained. Tools-partition free
space was then 83,033,100,288 bytes, enough for the earlier roughly 60 GB used-
space plan plus its reserve.

See [capture workflow](../vhdx-capture.md) and
[laptop diagnosis](2026-11-29-operator-status.md).
