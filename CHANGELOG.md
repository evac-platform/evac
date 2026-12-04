# Changelog

## Unreleased

## Scout 1.3.1 -- 2026-12-04

- Open the contextual EVAC Prime PowerShell from the Scout taskbar,
  with Prime commands loaded, without blocking the taskbar.

## Builder 1.2.8 -- 2026-12-04

- Fix the Windows PowerShell USB dropdown enumeration and require the user
  to choose a fresh target after a refresh. Copy confirmations, FAT32 checks,
  and the no-format policy are unchanged.

## Scout 1.3.0 and Builder 1.2.7 -- 2026-12-04

- Restore the original WinPE startup path, show Prime first, and reserve
  taskbar space without stealing keyboard focus. Draw shortcuts on the last
  visible console row.
- Bundle verified Explorer++ from upstream in every confirmed Scout build.
  Open it from the taskbar or Maintenance & Tools; no Explorer++ binary is
  included in the Windows Builder installer or Scout scripts archive.
- Scan deployment disks in the background, allow an explicit rescan, and
  show confirmation directly when only one disk is eligible. Restore
  verification and destructive-operation confirmations remain required.
- Require Builder 1.2.7 or newer for Scout scripts 1.3.0.

- Prebuild the C# helpers (VHDX capture, VHDX restore, Macrium reader, image read lease) into DLLs
  when the recovery image is assembled, so first use no longer compiles them in WinPE (about
  4-5x faster to load on a warm desktop). The runtime loads a DLL only when its manifest matches
  the DLL's SHA-256 and every shipped source file's SHA-256; otherwise it compiles the sources in
  memory exactly as before. Also compare VHDX read-back eight bytes at a time and skip the Pester
  install in CI when a 5.x version is already present. No verification step was removed.
- Prebuild three more compile-on-first-use helpers: the launcher console-maximize helper (every
  boot, with its own verifier in `launcher/ConsoleHost.ps1`), the volume read-only flag query and
  the GPT layout reader (moved from inline `Add-Type` to `.cs` files in `src/Storage`).
- Hash large files with a 1 MiB sequential-scan buffer instead of `ComputeHash(stream)`/`Get-FileHash`
  (4 KiB reads on .NET Framework): about 2-3x faster on a cached 1 GB file. Applies to Builder WIM/ISO
  hashing, deployment planning, image management and the VHDX restore/capture whole-image hashes
  (`Get-PrimeFileSha256 -NoActivity`). Digests and comparisons are unchanged.
- Overlap I/O and hashing in the VHDX restore copy: a reader thread reads and hashes the next
  1 MiB blocks (bounded queue of four) while the writer writes the previous one, for both the
  write pass and the full read-back. Ordering is unchanged: the boot prefix stays held back until
  the whole source digest matches, then it is committed and the entire destination is read back
  and hashed. Failures and cancellation on either side stop both. Native WinPE restore timing and
  boot qualification of the new build remain pending.
- Scout 1.2.2.2 adds stay/reboot/shutdown choices to the existing WIM, MRIMG and
  VHDX restore confirmation, accepting either letter case. Queue power actions
  only after successful verification and perform them after workflow/TUI cleanup
  through the guarded WinPE host, including `evac rollout`.
- Scout 1.2.2.1 fixes VHDX restore progress aborting on disk sizes above the
  Int32 range in Windows PowerShell 5.1. Explicit floating-point overloads keep
  progress arithmetic from narrowing byte counts; active-worker regression
  cases cover 500,107,862,016 bytes, 4 TiB, completion and a zero total.
- Record Scout 1.2.2 synthetic WinPE VM VHDX restore qualification: full 1 GiB
  overwrite/read-back, unchanged source hash and offline destination. Real Windows
  capture/restore, Windows boot and physical-hardware qualification remain pending.
- Harden host qualification setup: reject untrusted pre-existing owners/ACLs,
  links and hard links, create protected directories atomically, pin paths and
  replace scripts with fresh secured files. Remove recursive installer cleanup;
  uninstall unregisters the task and retains files/requests for reviewed cleanup.
- Add a guarded WinPE VHDX-to-disk restore service, discovered TUI choices and
  `evac rollout -Mode Vhdx`. Verify source custody/file SHA-256, require matching
  capacity/sector size and explicit overwrite confirmation, restore sparse zeros
  and verify complete logical read-back. Keep the destination offline. Native
  WinPE write/boot qualification remains pending.
- Add a separate host qualification broker (`broker/Host`): one fixed, disposable-fixture
  `Test-VhdxReader` operation with no caller-supplied script, path or disk, a SHA-256
  pinned payload and a protected queue. It cannot restore or open a physical disk. The
  DISM broker and its ten-operation allowlist are unchanged.

- Add the [product model](docs/product-model.md): Prime as the shared,
  capability-driven engine, Scout standard and pre-generalized capture, and
  Ranger's planned automatic generalized capture (isolated staged copy and
  Sysprep, never on the source), with Hyper-V/native VHDX boot, persistence,
  source-preservation, destination and failure qualification gates. Docs only;
  no implementation or new qualification evidence.

## Builder 1.2.6 -- 2026-12-01

- Record the user-configurable Ranger VHDX builder roadmap: official user-owned
  Windows input, EVAC's own DISM trimmer, selected removals and signed INF drivers,
  browser/Edge/WebView2 boundaries, build reporting and hardware validation goals.

- Hide the healthy ADK/WinPE/helper details above the Builder controls. Missing
  prerequisites and inspection errors remain visible with their setup actions.

- Builder 1.2.6 adds a Windows-subsystem launcher for the installed shortcut
  and setup's Open Builder action. It starts the existing Windows PowerShell
  5.1 UI without a console, preserves the caller token, and reports startup
  failures with a bounded diagnostic under the user's local application data.
  Scout scripts remain 1.2.1.2; no build, broker or script-update behavior changes.

- Align current documentation with independent Builder/Scout releases,
  prerequisite replacement, verified script activation and remaining limits.
  Scope home-server/Ventoy moving and retention to the owner's personal lab.
- Builder 1.2.4's console-free startup follow-up is implemented in the 1.2.6
  release; installed-shortcut qualification passed.

## Builder 1.2.4 and Scout scripts 1.2.1.2 -- 2026-11-30

- Builder 1.2.4 fixes repeated Apply/Later dialogs by stopping/guarding the
  completion timer before modal UI or elevation, resuming only for Apply.
- Installed Builders accept independently versioned stable Scout ZIP assets,
  verify GitHub/per-file SHA-256 and minimum Builder, and activate whole sets
  with protected staging, atomic state and current/previous/baseline fallback.
- BuilderRoot and ScriptSetRoot are separate. Inspection/build workers remain
  unelevated; bundle and writable data paths remain Builder/data-root based.
  The fixed ten-operation DISM broker never executes build scripts.
- MSI embeds a trusted data-root initializer and preserves legacy work/output
  data and permissions while protecting script storage. No installed writable
  script is executed as SYSTEM. Packaging requires a clean committed release
  tag on main; Builder and Scout versions remain independent.
- All 1,298 Windows unit tests and Linux CI passed. Legacy 1.1.7 migration,
  corrected Builder 1.2.4 installation and first live scripts 1.2.1.2 activation
  passed; all 164 applied files and protected ACLs were verified. Extended fault,
  second-download rollback and new-media qualification remain separate.
- Scout 1.2.1.1 was unpublished after the modal incident. Builder 1.2.3 was an
  unpublished candidate; defective local installer copies were removed.
- Public Builder 1.2.4 bundles scripts 1.2.1.2. The accepted local candidate
  bundled 1.2.1.1 and updated to 1.2.1.2. These version-only script revisions
  do not qualify newly built or booted recovery media.

## Scout scripts 1.2.1 -- 2026-11-30

- First independent script-set release with a minimum Builder version and
  per-file manifest. Subsequent live testing exposed Builder 1.2.2's WinPS
  release-array enumeration defect, corrected in the later Builder candidates.

## Internal Builder 1.2.1--1.2.3 candidates -- 2026-11-30

- Separated shell/payload roots and worker processes, then added release
  discovery, protected activation and explicit offers. Corrected WinPS REST
  array enumeration. These candidates were not public Builder releases;
  detailed source/artifact evidence remains in the Builder qualification record.

## Builder 1.1.7 -- 2026-11-30

- The supported build profile now targets ADK/WinPE `10.1.26100.9457`, the
  version unified setup installs. Builds no longer fail the ADK version check
  on a fresh install. The exact-version requirement is unchanged.
- Unified setup now detects an installed ADK or WinPE add-on whose version
  differs from the required one and asks whether to uninstall it and install
  the required version. It verifies the replacement downloads before removing
  anything, stops with the log path if removal fails, and checks the installed
  version afterwards. Choosing No keeps the ADK and installs only EVAC.
- Fixed an error when ticking wireless support before it had been prepared.

## Builder 1.1.6 -- 2026-11-30

- Added a unified setup EXE with independent, checked-by-default choices to
  install Windows ADK/WinPE and the build helper. Selected components install
  within one setup flow, with the original license terms and administrator consent.
- Setup shows the active download, verification and installation stage, an
  animated activity bar and elapsed time. Errors retain logs and stop later steps.
- Removed the MSI's after-install ADK handoff. The raw MSI remains available
  for Builder-only deployment. In-app updates prefer the unified setup EXE.

## Builder 1.1.5 -- 2026-11-30

- The MSI offers to open Builder and set up missing ADK prerequisites when it
  finishes. Builder downloads Microsoft-signed ADK and WinPE setup packages,
  displays their original Microsoft license terms for explicit acceptance,
  then installs only Deployment Tools and the WinPE add-on in order. Setup
  skips installed components, refreshes readiness and never requests a restart.
- Existing installations can use Set up ADK and WinPE. Manual setup remains
  available for unsupported ADK families and offline installers.

## Builder 1.1.4 -- 2026-11-30

- Prerequisite buttons disappear as each component becomes ready. The entire
  setup button row collapses once the ADK, WinPE add-on and helper are installed.
- Builder checks GitHub for stable Builder updates when opened. Check for
  updates and Install update are also available in the window. Installation
  requires confirmation; downloads run in the background and are checked
  against GitHub's SHA-256 digest before Windows Installer starts.
- Manually downloaded newer MSIs upgrade the existing Builder using its stable
  upgrade identity, preserve custom install locations, and keep build files.
  Builder holds its source file open so Windows Installer can detect it in use.

## Builder 1.1.3 -- 2026-11-30

- Fixed missing ADK and WinPE prerequisite messages covering the download and
  setup buttons in EVAC Builder. Status text and actions now occupy separate
  automatically sized rows; actions wrap at narrow widths and the build fields
  scroll when needed. Rechecking prerequisites and resizing recalculate the layout.

## Unreleased
- Record Scout 1.2.2 synthetic WinPE VM VHDX restore qualification: full 1 GiB
  overwrite/read-back, unchanged source hash and offline destination. Real Windows
  capture/restore, Windows boot and physical-hardware qualification remain pending.

- Started the 1.2 stable line now that VHDX capture is confirmed: Scout
  (`Platform.Version`) and EVAC Builder are both 1.2.0. Scout 1.1.2 and
  Builder 1.1.7 keep their released names.
- EVAC Builder now has its own version in `build/BuilderVersion.psd1`, used by
  the window, MSI, setup EXE and update checks, so Builder releases no longer
  change the Scout media version and vice versa.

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

- Added an explicit used-space VHDX capture option that requires the selected
  source disk offline without setting its read-only attribute. Volume locks
  protect allocation discovery until offline state is established; full
  read-back, original-state restoration and verified publication remain required.
  Failed captures now retain their source-protection state.

- Added the EVAC Builder window (`build/Start-EvacBuilder.ps1`) and an MSI
  installer for it (`installer/`). It builds a WIM or ISO from the installed
  Windows ADK WinPE add-on through the existing build script, ships the portable
  browser with its notices, and can copy the ISO to a pre-formatted FAT32 USB
  stick. The elevation broker also accepts the dedicated `C:\ProgramData\EVAC`
  folder for installed copies.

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
