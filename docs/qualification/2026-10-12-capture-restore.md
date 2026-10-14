# Capture and Windows volume Restore candidate -- 2026-10-12

Final artifact: WinPE-Recovery-CaptureRestore-20261012-r2.

- ISO SHA-256: 063964f9b2dd6b5f67c42d9c575f9bad4a4fd881e367a86b3c2f5af2cf475e06
- WIM SHA-256: 8fb4adb3f531b51db02482db173e0a3e25f17ebaccfd7d940679f78885a821ec
- Build plan: 7d732782-1963-4b6c-bcb3-c494c269708e.
- All 18 required artifact checks passed; source content remained unchanged and
  the marked assembly workspace was removed.
- Final Windows PowerShell 5.1 / Pester 6.1.0 run: 640 passed, zero failed or
  skipped. Source validation and PowerShell syntax checks passed.

## Implemented behavior

Repository selectors search on entry; S is retired. Manual paths remain a
fallback and blank input cancels. Restore Windows Volume is option 16, with
repository, image, empty Windows target and EFI choices by displayed number,
then one full review and Y/N approval. Native application, boot files, evidence
and structural verification follow automatically. Selection/operation failures
are retained in analytics; native logs and immutable journals persist outside
the published repository.

Restore has separate WindowsVolumeCapture plans and verification operations.
Generalized deployment continues rejecting this capture type. No clear, format
or repartition is performed by Restore. Native expanded image size plus a
conservative margin drives space checks. Fresh source hashes, metadata and
stable target identities gate execution and later boot/evidence stages.

## Native integration records

The fixed, disposable Generation 2 WinPE-Qualification VM booted the final ISO.
Home reported trusted automatic SNTP time synchronization during networking
initialization and Eastern daylight time, without a manual sync action.

On the first candidate, unchanged capture services completed native Speed
capture, verification, evidence and publication with one Y confirmation. The
fixture was explicitly synthetic, not a Windows registry hive. Cancellation
before capture wrote no staging. The test corrected an eleven-day VM clock
error automatically through networking initialization.

An initial Restore test correctly stopped when WinPE omitted IsReadOnly for the
mounted FAT32 EFI partition. The fix reads native mounted-volume flags via its
volume GUID; failed queries remain unknown. Five new tests cover true/false,
failure, existing native flags and rejecting arbitrary filesystem paths.

With the fix applied in the disposable runtime, native Restore passed its five
prompts, image apply, BCDBoot, evidence and structural/BCD checks. Nine immutable
journal snapshots and the persistent native log were retained. A fresh final-ISO
Restore run is recorded separately below.

The restore source was an explicitly synthetic native WinPE WIM fixture copied
from the first candidate DVD, SHA-256
6711315daa491cbe279cc586b7400eab3c341bd3ce4b69fee03bec2fec5aa21b.
It is not the user's captured Windows installation. Test disk preparation used
separate qualification code on a freshly broker-created RAW 16 GiB VHDX, with
identity checks before GPT/EFI/MSR/NTFS preparation. Production Restore contains
none of those preparation mutations.

## Qualification limits and next gates

Structural verification does not prove restored Windows boots. BootTested is
false. The genuine Windows-Test2 image has separately passed retained-image
integrity checks; restoring it to an explicitly selected disposable target,
booting it and verifying installation identity remains the next milestone.
Full-machine EFI/MSR/WinRE capture/reconstruction and broader hardware coverage
follow; volume recovery cannot supply original missing partition contents.

Final delivery targets Desktop because the user is away and Ventoy unplugged.
USB copy and superseded USB build cleanup remain pending reconnection. Local
superseded platform artifacts are removed only after final qualification and a
checksum-verified Desktop ISO copy. Captures and analytics are preserved.


## Final ISO native result and delivery

Final ISO run passed without runtime patches. Fresh target stable identity:
60022480109CA5B2CC347D96F94D5C49. Four numbered choices and one Y confirmation
completed apply, BCDBoot, bound evidence and automatic structural/BCD verification.
Mounted EFI IsReadOnly was false with NativeVolumeFlags as its assessment source.
All nine immutable journal snapshots and the persistent native log were retained.
Source checksum remained unchanged. BootTested remains false.

Desktop ISO copy SHA-256 matched the final source ISO. Checksum sidecar and short
test instructions were saved alongside it. Nine superseded local dist/Desktop
artifacts were removed, reclaiming 2.44 GiB. Local dist now contains only the final
platform build and sidecars. Ventoy copy and old USB build cleanup are pending.
