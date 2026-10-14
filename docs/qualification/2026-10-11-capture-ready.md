# CaptureReady qualification — 2026-10-11

Built `WinPE-Recovery-CaptureReady-20261011.wim` and optional ISO using pinned
local AMD64 en-US ADK inputs. Build plan `c0b168b7-1832-45f7-a579-ac2fd722fc13`
completed in 349.49 seconds; source WIM unchanged and marked workspace removed.

- WIM SHA-256: `da1b2a5cfca1f5b041704d503f4945a3c58d8375d579b570c592a3b49670fbb5`.
- ISO SHA-256: `6de8d763ddadcbf315af6bd4351871e037feb8740632b0860586d5468f27e6c9`.
- Artifact verification passed all 18 checks. All 588 unit tests passed under
  Windows PowerShell 5.1 / Pester 6.1.0; syntax and repository policy checks passed.

The exact ISO booted to the TUI in the marked disposable Generation 2 UEFI VM.
Automatic boot SNTP succeeded without menu input. Runtime timezone was
Eastern Standard Time, DST active, offset -240 minutes. A second qualification
set only the disposable VM clock back eleven days, initialized untrusted time,
then initialized the networking module with the normal profile. Validated SNTP
automatically corrected 11.0000201852639 days without a discovery wait.

The native heartbeat ran and preserved the operation return value. Native
synthetic single-WIM capture used Speed (DISM None). Cancellation required one
prompt and wrote no staging. One affirmative confirmation then completed capture,
read-only verification, evidence persistence and atomic publication. Persistent
DISM log was present, staging empty, catalog Available and verification Passed.
Published Image Set `5e878671-0cd7-45c4-9bce-765dd08b1026`; native WIM SHA-256
`d2faadac6bc4c90e727d48f2acae701cffbd2358b429574a71bd7c68a440e2e8`.
Native evidence `recovery-analytics-capture-ready-20261011.json` retained through
read-only VM log export. Test source hive fixture removed; VM stopped.

Copied ISO to the identity-checked Ventoy USB and independently verified the
destination SHA-256. Removed superseded CaptureSimple ISO/WIM and sidecars from
local dist and USB, reclaiming 1,621,481,776 bytes. Captured images, analytics,
failed staging, other rescue tools and qualification evidence preserved.

This qualifies the new capture/time/progress runtime in the disposable VM. The
physical Windows capture audit applies to the preceding CaptureSimple build;
physical hardware testing of CaptureReady remains pending. Neither run proves
restored Windows bootability. Restore source inspection was added afterward and
is not included in this ISO.
