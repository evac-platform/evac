# VM capture, wipe and restore rehearsal -- 2026-10-20

Build: WinPE-Recovery-NetZone-20261014-r2 (ISO SHA-256
febe106a8d51b1869afecac5000f15bf81793e915cbed1541fcc1db29997b059), booted in
the fixed Generation 2 WinPE-Qualification VM.

Purpose: rehearse the technician sequence for a physical test (plant a canary,
capture, wipe the disk, restore, find the canary) before doing it on hardware.

## Setup

- Source: the VM's disposable restore-target disk (SCSI 0:3, a broker-owned
  VHDX), whose Windows volume held a small WinPE-based fixture from the
  2026-10-12 qualification. It is not a real Windows installation.
- Repository: the existing `C:\RecoveryImages` repository on the separate
  Analytics disk.
- Canary: `canary.txt` containing `CANARY-20261020-ORANGE-PELICAN-7731`, planted
  at the root of the source volume from Command Prompt.

## Result

1. Capture through the TUI (Speed): 87.6 s capture, verification and publication
   passed; image set published.
2. The disk was wiped and prepared with diskpart. Restore initially reported
   "No eligible choices are available" because diskpart's drive letter on the
   EFI partition is not reported by `Get-Partition`. Assigning the letter with
   `Add-PartitionAccessPath` fixed it. See
   [volume restore](../volume-restore.md#preparing-an-empty-target-2026-10-20).
3. Restore applied the image and the canary was present afterwards, but then
   failed at "The planned deployment evidence marker already exists": the
   captured volume was itself a previous restore result and carried its own
   `restore-evidence.json`. Recorded in
   [volume restore](../volume-restore.md#capturing-a-volume-that-was-itself-restored). Fixed the same day: any inherited marker is now kept under a `.previous-` name and replaced (the one here was 960 zero bytes, so unparseable files are preserved too).
4. After renaming that inherited marker, re-capturing, re-wiping with the
   corrected procedure and restoring again, Restore completed: image applied,
   boot files written (`S:\EFI\Microsoft\Boot\bootmgfw.efi` and `BCD`), new
   evidence written, and offline structural verification passed. The canary was
   present with the planted text.

## Limits

- Windows boot was not tested: the fixture is WinPE content, not a captured
  Windows installation. BootTested remains false.
- Nothing here used the physical Windows-Test2 image. That repository's expanded
  size does not fit the host's free space for a VM target, and the VM broker
  cannot attach a physical drive.
- Both image sets and the restore diagnostics remain on the Analytics disk as
  qualification records.
