# Changelog

## Unreleased

- Built Scout 1.1.2: the VHDX capture menu now offers a single mode (offline
  used space, Windows NTFS disks; the online used-space and whole-disk menu
  choices were removed, engine modes retained), and choosing a saved browser
  profile creates the `EvacBrowser` folder structure when it is missing.

- Renamed the planned Voyager environment to **EVAC Ranger**, the Tiny11-based
  full Windows environment. Scout remains WinPE; Prime / Prime TUI remains the
  recovery engine and interface. Ranger implementation has not started.

- Grouped default standalone evidence output under `EvacEvidence`: analytics,
  restore diagnostics and VHDX diagnostic reports. Image/capture roots stay at
  the top level, and capture-bound metadata remains with its image.

- VHDX captures now keep a flushed stage/progress journal on the selected
  destination beside the image. Read-back results are saved before file hashing,
  source restoration has a separate record, and publication/failure stages are
  retained for diagnosis of interrupted captures.

- Fixed the offline used-space option failing on `FSCTL_GET_NTFS_VOLUME_DATA`
  after locking NTFS. The locked path reads boot/MFT/$Bitmap metadata from the
  disk and checks it against the reviewed online map. Full read-back and source
  restoration remain required. Native volume-control errors now include their
  Win32 code and system message.


- Added an MSI build for the EVAC Builder (`installer/`). The elevation broker
  also accepts the dedicated `C:\ProgramData\EVAC` folder for installed copies,
  and the Builder can install the build helper itself.
- Added an explicit used-space VHDX capture option that requires the selected
  source disk offline without setting its read-only attribute. Volume locks
  protect allocation discovery until offline state is established; full
  read-back, original-state restoration and verified publication remain required.
  Failed captures now retain their source-protection state.


- Added the EVAC Builder window (`build/Start-EvacBuilder.ps1`): builds a WIM or
  ISO from the installed Windows ADK WinPE add-on through the existing build
  script (review plan, then confirmed build) and can copy the ISO to a
  pre-formatted FAT32 USB stick without formatting or erasing anything.

- Renamed the project from "WinPE Recovery Platform" to EVAC (Extract, Verify,
  Archive, Capture): Prime (engine and TUI), Scout (WinPE environment and build
  system), the `evac` command, renamed build entry points and default outputs,
  and renamed elevation/VM brokers. The project is now licensed
  GPL-3.0-or-later. Existing broker installs must be migrated; see
  docs/rebrand/BROKER-MIGRATION.md.

## 1.1.0 -- 2026-11-25

- Removed the MRIMG experimental menu label and test-only review warning after
  operator-reported successful restores over an existing disk and to a wiped
  disk. Supported-format restrictions and all verification/target guards remain.

- Maintenance & Tools > Wipe Disk offers a numbered disk picker, full partition
  review and one confirmation for a quick partition clear. WinPE-only execution
  refuses protected/uncertain disks and removable recovery media, rechecks native
  hardware, journals failures and verifies the result is RAW after rescan. It
  leaves restore engines unchanged and does not zero every sector.

- MRIMG inspection and restore accept custom capture names and renamed files
  without requiring an image-ID prefix. Split-image and foreign-file dependency
  checks remain enforced independently of the file name.

- Restore of complete Reflect 8 GPT/512-byte disk images (`.mrimg`) to an explicitly selected
  whole disk from Deployment > Restore Macrium Reflect Image, without Macrium
  software. It uses an independent reader (see docs/FORMAT-PROVENANCE.md) with per-block MD5 checks,
  verifies the whole image before erasing, writes the partition table last and
  reads every block back. Encrypted, incremental, differential, split and
  multi-disk images are refused with a reason. The handoff reports successful
  decode and scratch-file restore of one operator-owned image. The operator
  also reports successful hardware restores to existing and wiped disks;
  Windows boot/sign-in verification remains separately pending. See
  [docs/macrium-reflect-image.md](docs/macrium-reflect-image.md).

## 1.0.0 -- 2026-11-25

First source release, focused on offline Windows-volume capture and restore.

- Windows PowerShell 5.1 console interface with grouped menus and numbered,
  explicit repository, image and target selection.
- Native DISM WIM capture, verification and gated repository publication.
- Restore to an empty Windows partition, replace an existing Windows partition,
  or rebuild a selected disk with EFI/MSR/Windows partitions.
- Guarded EFI discovery and access-letter assignment, plus reviewed missing-EFI
  creation from free space or supported shrinking of an empty Windows target.
- Protected verification reuse within a restore attempt, compact progress,
  wrapped errors, full-details paging, journals and analytics.
- Empty-partition and already-RAW-disk handling fixes from physical restore tests.
- Local ADK build, artifact provenance and checksum checks; opt-in bootable ISO.

Qualification includes exact-ISO VM boot, native disposable RAW-disk layout
execution and verification, and an operator-reported physical restore of an
uncompressed capture after whole-disk rebuild followed by Windows boot and sign-in.
That physical report did not include a new analytics dump or exact build ID.

Generalized deployment, standalone repair/layout pages, full-machine recovery,
VHDX migration and EFI creation/shrink retain their documented qualification
boundaries. Compressed-image physical restore and broad hardware compatibility
are not established by the successful uncompressed-image test.

Only project-authored source and build instructions are released. Windows PE,
Windows/ADK components, drivers, optional third-party tools and generated images
are not distributed. See [release notes](docs/releases/v1.0.0.md).
