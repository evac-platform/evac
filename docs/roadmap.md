# Roadmap

## Current qualified capture baseline -- 2026-10-11

- Modular PowerShell 5.1 runtime, shared provider and safety contracts, TUI,
  stable storage discovery, repository search, staged ADK WIM/ISO assembly and
  provenance verification are implemented. Keep runtime/build/plugin boundaries.
- Physical offline Windows capture completed on the user's Framework through
  Ventoy using CaptureSimple. Windows-Test2 is published, catalog Available,
  verification Passed, and an independent full-file SHA-256 matches its recorded
  checksum. All 48 runtime checks passed. See
  [physical capture audit](qualification/2026-10-11-physical-capture.md).
- Capture uses explicit source/repository selection, one combined review and
  simple Y/N approval. Capture, verification, evidence and publication then run
  automatically with bound identities and fail-closed transitions. Failed
  staging and native diagnostics are preserved.
- CaptureReady is built, artifact-verified, boot-tested in the disposable UEFI
  VM, and checksum-verified on Ventoy. Superseded local/USB builds were removed.
  It adds automatic network time sync during module initialization without a
  discovery wait, Eastern timezone with offline Windows correction, Speed as the
  TUI capture default with compression choices, inspection heartbeats and real
  hash-byte progress. See [qualification](qualification/2026-10-11-capture-ready.md).
- 588 unit tests passed before this build. Native tests corrected an eleven-day
  VM clock error automatically and completed one-confirmation Speed capture,
  verification and publication. Physical CaptureReady testing remains pending.
- This establishes capture and retained-image integrity, not restored-Windows
  bootability or full-machine backup. Captured scope is the Windows volume only.

## Combined CaptureRestore test candidate -- 2026-10-12

CaptureRestore-20261012-r2 is built and passes 18 artifact checks, native UEFI
boot and a full prepared-target native Restore/BCDBoot/structural verification
run on a fresh disposable VM disk. All 640 Windows PowerShell 5.1 unit tests
passed. Automatic repository search replaces S-to-search. Desktop delivery is
checksum verified; superseded local builds were removed. Ventoy is unplugged.
See [qualification](qualification/2026-10-12-capture-restore.md).

The native Restore source is a labeled WinPE fixture. A genuine restored Windows
boot with expected installation identity remains outstanding; the fixture does
not satisfy that gate. Capture and retained-image integrity remain qualified
within the scope above.

## Next milestone -- Windows volume restore and boot qualification

1. Implemented for the combined CaptureRestore candidate: source integrity and
   native WIM inspection; expanded-capacity checks; separate guarded restore
   planning/execution/verification; automatic repository search; numbered source
   and prepared Windows/EFI target selection; one Y/N approval; retained native
   diagnostics and journal snapshots; automatic structural and BCD verification.
2. Initial restore scope is an empty prepared NTFS target and accessible FAT32
   EFI partition on a GPT/UEFI disk. No erase, format or repartition is included.
3. Qualify native integration on disposable VM storage, then restore a genuine
   captured Windows installation and verify its boot and installation identity.
   Physical testing must use a separately selected disposable target. Synthetic
   fixtures do not prove restored Windows bootability.

See [volume restore contract and acceptance gates](volume-restore.md).
Existing GeneralizedDeployment planning/execution remains a separate workflow
and deliberately rejects the user's WindowsVolumeCapture. Do not relabel images
or weaken that boundary to enable restore.

## Later recovery and release milestones

- Full-machine EFI/MSR/WinRE capture and reconstruction, distinguishing volume
  recovery from complete disk recovery. Windows-only captures cannot supply
  missing boot/recovery partitions or their original contents.
- Complete broader layout, boot-repair and generalized deployment qualification.
  Existing guarded providers, plans, journals and structural verifiers are
  implemented; consult individual qualification records for exact tested scope.
  Structural verification alone never proves Windows booted.
- Broaden physical hardware, storage, network and encryption coverage; retain
  exact build identity and diagnostics. Define resume/reinspect policy before
  implementing any automatic continuation of interrupted writes.
- Signed reproducible release qualification, dependency provenance and licensing
  review. Preserve independent runtime, build and plugin ownership.

## Retention

After replacement artifact verification, native boot testing and identity-checked
USB checksum verification, keep only the current platform WIM/ISO and sidecars in
local dist and on Ventoy. Preserve analytics, captured images, failed staging,
other rescue tools and qualification records.
