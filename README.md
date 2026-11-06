# WinPE Recovery Platform

An open-source, portable Windows PE platform for deployment, native WIM imaging,
recovery, diagnostics, repair, networking, driver loading, and technician tools.
The primary artifact is a WIM under `dist/`; bootable ISO generation is
implemented as an explicit opt-in output. Exact candidates have booted through
Ventoy on physical hardware and as ISOs in a disposable UEFI VM.

## Vision and goals

- Provide a small, auditable WinPE bootstrap and technician experience.
- Keep disk discovery, imaging, deployment, repair, diagnostics, networking,
  logging, and plugins behind independent module boundaries.
- Use native Windows servicing and imaging facilities rather than bundling
  proprietary recovery products.
- Make hardware and image selection explicit and safe on unfamiliar machines.
- Prefer Windows PowerShell 5.1 compatibility unless a component documents a
  different runtime.

## Development status -- updated 2026-11-04

**New priority: [whole-disk VHDX capture](docs/vhdx-capture.md)** for migrating the
Windows Server 2022 Pathfinder server to a VM. Menu option 18 supports explicit
multi-disk selection, one review/Y, native cloning, full logical read-back,
source flag restoration and verified publication. Genuine server boot and
Pathfinder checks remain required; WIM volume capture/restore remains separate.
Native GPT/MBR fixture capture, full logical comparison, source restoration and
publication passed with corrected source `6a0e257`. Candidate
`WinPE-Recovery-VHDX-20261104-r2` passes 18 artifact checks. On November 5,
option 18 on the exact r2 ISO captured both disposable GPT and MBR disks,
verified every logical byte, restored the source flags and published the set.
Use `WinPE-Recovery-VHDX-20261106-r5` for new captures. Option 18 now offers
**Used space**, which skips free NTFS clusters while retaining disk capacity
and layout. The exact r5 ISO verified and published a 350 MiB VHDX from a
512 MiB GPT fixture. Server 2022 boot and Pathfinder checks remain pending.
See its [qualification record](docs/qualification/2026-11-04-vhdx-capture.md).
The earlier qualification evidence below applies to its named builds.

**Physical Windows-volume capture is proven; restore integration is proven on
disposable VM storage. Restored real-Windows boot remains unqualified.** The
survey baseline is `14a444f` (2026-10-21); its GitHub CI passed. The latest
recorded qualified browser build is `WinPE-Recovery-Chromium-20261102-r1`, built from clean
`766a101`, with 18 artifact checks and native VM browser/menu testing passed.
The Desktop ISO is hash-verified; Ventoy delivery is pending USB reconnection.
Its historical fallback was `OverwriteRestore-20261020-r3`; current retention is
recorded in the latest qualification record.

The PowerShell 5.1 console TUI provides storage, networking, driver recovery,
diagnostics, image catalogs, capture, deployment, restore, time controls and
analytics. Repository selectors search connected storage on entry, retain manual
paths and cancellation, and always require explicit numbered selection. A
PowerShell/CLI path remains available with `-NoTui` and if TUI initialization fails.

- **Capture:** explicit source/repository selection, one review and one Y/N
  approval cover capture, verification, evidence and gated publication. The
  physical Framework/Ventoy `Windows-Test2` capture passed a full retained-WIM
  checksum audit. This is a Windows-volume image, not a complete disk backup.
- **Restore:** a separate WindowsVolumeCapture workflow offers an empty prepared
  target, replacement of one Windows partition, or whole-disk wipe followed by
  EFI/MSR/Windows reconstruction. One review and affirmative confirmation cover
  the selected mutations. Source integrity, expanded capacity and fresh stable
  identities are checked; native logs and journals are retained.
- **Qualification:** the October 20 candidate passed 18 artifact checks and
  native UEFI VM tests of both overwrite modes, with image apply, BCDBoot,
  structural verification and canary recovery. The record reports 707 unit
  tests passing under both PowerShell 7 and Windows PowerShell 5.1. The source
  image was a synthetic WinPE fixture; `BootTested` remains false for restored
  Windows. Physical testing of the overwrite modes remains outstanding.
- **Other workflows:** generalized-image deployment has guarded empty-target TUI
  execution, but genuine generalized-Windows application/boot remains
  unqualified. Boot Repair and the standalone Bare-Metal Layout page remain
  diagnosis/planning surfaces; their shared executors are separate. Restore
  reuses the guarded layout executor for its explicitly approved wipe mode.

See the [physical capture audit](docs/qualification/2026-10-11-physical-capture.md),
[capture/restore rehearsal](docs/qualification/2026-10-20-vm-capture-restore-rehearsal.md),
and [overwrite restore qualification](docs/qualification/2026-10-20-restore-overwrite-vm.md).
The immediate priority is corrected VHDX release verification followed by real Server 2022
VM boot and Pathfinder validation. A genuine Windows-volume WIM restore and boot
on explicitly selected disposable storage follows, then physical qualification
and broader hardware coverage.

Full-machine backup/recovery development started on 2026-10-28 with a read-only
`machine.capture.assess` command and versioned source blueprint. It accounts for
EFI/MSR/Windows/WinRE and reports unsupported or inaccessible partitions. It
creates no backup and authorizes no mutation; multi-partition content capture,
publication and recovery execution remain the next implementation steps.
The next increment adds `storage.gpt-layout` for fingerprinted native GPT
reconstruction metadata, including all attribute bits and partition names.
`machine.capture.prepare` now binds fresh source/GPT records to an explicitly
selected repository on another discovered disk and checks aggregate capacity.
Native disposable-VM qualification and capture execution remain pending.
See [full-machine recovery](docs/machine-recovery.md) and
[GPT inspection](docs/gpt-layout-inspection.md). Physical testing is deferred.

See the canonical [project context](docs/project-context.md),
[architecture](docs/architecture.md), [build](docs/build.md),
[core operation contracts](docs/operation-contracts.md),
[operation confirmation](docs/operation-confirmation.md),
[image repositories](docs/image-repositories.md),
[offline capture planning](docs/capture-planning.md),
[offline deployment planning](docs/deployment-planning.md),
[boot-repair planning](docs/boot-repair-planning.md),
[bare-metal layout planning](docs/layout-planning.md),
[operation journals](docs/operation-journals.md),
[safety](docs/safety.md),
[technician TUI interaction model](docs/tui-interaction-model.md),
[testing and qualification](docs/testing-and-qualification.md),
the [Windows volume restore contract](docs/volume-restore.md),
and the [roadmap](docs/roadmap.md).

## Prerequisites

Cross-platform documentation and source checks run on Linux. Actual image
assembly requires a supported Windows build machine with a locally installed
Windows ADK and Windows PE add-on. The project will not download those products.

Operators supply their own licensed `boot.wim` (or another `.wim`) explicitly.
The repository copy is never selected automatically or modified in place.
Build commands resolve the canonical local ADK/WinPE tree; explicit root overrides
support nonstandard installations. The repository supplies no ADK packages.

```powershell
# Read-only validation; does not produce or copy an image.
$sourceWim = Read-Host 'Path to your source WIM'
./build/Test-RecoveryBuildPrerequisite.ps1 `
    -SourceWim $sourceWim `
    -ImageIndex 1
```

The prerequisite command runs from an ordinary, unelevated Windows PowerShell
5.1 session once the [WinPE elevation broker](broker/README.md) is installed
(one-time, elevated: `broker/Install-CodexWinPEElevationBroker.ps1`), and
resolves the canonical ADK/WinPE tree itself; `copype.cmd` and
`MakeWinPEMedia.cmd` do not need to be on `PATH`. Supply `-AdkRoot` only for a
nonstandard ADK installation.

Generated artifacts belong under `dist/` and are never committed. The canonical
defaults are `dist/WinPE-Recovery.wim` and, only when requested,
`dist/WinPE-Recovery.iso`. Qualification builds use versioned filenames. After
replacement artifact verification and boot testing, retain the current build and
exactly one previous fallback. Keep WIM/checksum/provenance locally; deliver only
ISOs to Desktop and Ventoy, comparing their hashes against `dist/`. Verify USB
identity and the replacement hash before removing older platform builds;
preserve captured images, analytics, qualification records and other rescue tools.

## Legal limitations

Project-authored source is licensed under Apache-2.0; see [LICENSE](LICENSE).
Microsoft Windows, Windows PE, the Windows ADK, the WinPE add-on, drivers, and
third-party technician tools have their own terms. They are not distributed by
this repository. Contributors must have the right to use every build input and
must not commit proprietary binaries, Windows images, credentials, recovery
keys, customer data, or generated artifacts. This project is not affiliated
with or endorsed by Microsoft or Ventoy.

## Contributing and security

Read [CONTRIBUTING.md](CONTRIBUTING.md) before opening a change. Report
vulnerabilities according to [SECURITY.md](SECURITY.md), not in a public issue.

## Portable browser

An optional portable Chromium package can be included with `-ChromiumRoot`.
The console menu provides a launch action with an isolated temporary profile,
or an explicitly selected saved profile on a drive (created only on request;
bookmarks, history and settings persist, while sign-ins are expected to be lost
each boot and remain unconfirmed on hardware). The package is fully verified
once per session. Integration is implemented, but these newer changes are not
yet in a built or boot-tested image. An optional source-built PDH adapter and explicit software
output now render a working browser window in the WinPE VM, including local
HTML/JavaScript and bounded HTTPS checks. The integrated image passed artifact,
boot, browser-menu and profile-cleanup checks. Downloads and physical
qualification remain pending; see the
[November 2 compatibility record](docs/qualification/2026-11-02-chromium-software-compatibility.md).
See [browser preparation, licensing and status](docs/portable-chromium.md).
