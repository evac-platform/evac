# Network time and numeric capture disk identity — 2026-10-10

User reported rejected capture simulation on CaptureSpace and failed menu
network sync. The USB contains the earlier report only. Recorded SanDisk
StableId is all digits, which the capture validator incorrectly rejected as
a disk number. Numeric serials now require a unique exact StableId match in
fresh inventory; physical separation, path ownership, capacity and health
checks remain enforced. No disk-number lookup is introduced.

The explicit Time & Date network action now bypasses the automatic seven-day
correction limit and initiates lookup even if adapter discovery is unavailable.
It displays success/failure details and updates the latest operation status.
Automatic startup policy is retained. Failed time lookup never sets the clock.
The capture screen now displays the specific simulation validation reason.

Windows PowerShell 5.1: 119 focused tests passed (time, menu, storage binding,
planning, TUI and capture execution). Tests include numeric serials, missing
and duplicated identities, an eleven-day clock error, failed network lookup,
explicit lookup without adapter discovery, and displayed rejection reasons.
Real offline Windows capture remains pending the next field test.

Artifact and runtime validation completed 2026-10-11:

- Build plan 96737b7f-26c9-4351-be08-7e541931cb26 completed; source unchanged;
  marked working directory removed.
- WIM SHA256: 37fd367f8970b5364269be42714c35d907a499ba354fce7ee8ea5170f8272e8b.
- ISO WinPE-Recovery-TimeCaptureFix-20261010.iso, SHA256:
  cc576921bb23819675007b1cd441fe5db67a493fb0fc6a0fccb2c2a7c2e96e51.
- All 18 independent artifact checks passed.
- Fixed disposable Gen2 qualification VM booted the ISO to Home Succeeded,
  required modules initialized, wired Internet and trusted SNTP network time.
- Deliberately moved only this VM runtime clock eleven days behind, then ran
  the shared explicit synchronization service. Observed NetworkTimeDelta
  11.00:00:03.9124064, SynchronizationSucceeded=True,
  ClockCorrectionApplied=True, and successful network clock-correction detail.
  Screenshot retained in chat work/time-capture-fix-drift.png.
- Native Time & Date menu option 4 also displayed Network time sync: Succeeded.
  Screenshot retained in chat work/time-capture-fix-menu.png.
- The Hyper-V TypeText method was ignored by interactive PowerShell; performed
  the actual clock test using a noninteractive PowerShell command from the
  diagnostic Command Prompt. No host clock was changed.
- ISO copied to the positively identified SanDisk Ventoy USB and SHA256 matched.
  Superseded platform ISO/WIM files and sidecars removed from USB and local
  dist. Current WIM/ISO/provenance/checksum retained; other tools, analytics,
  captured images and qualification records preserved.
- Real physical offline Windows capture still awaits the user's next test.
