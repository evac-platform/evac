# EVAC

**Extract, Verify, Archive, Capture**

*Your backups should outlive the software that created them.*

EVAC is a format-independent recovery and imaging platform. Capture, verify,
and restore disk images, including legacy formats like Macrium Reflect 8
`.mrimg` backups.

> **Formerly "WinPE Recovery Platform".** This project was renamed to EVAC in
> November 2026. Commits before the rename, release notes, qualification
> records and a few stable identifiers (for example the build profile Id and
> the on-disk evidence markers) keep the earlier name on purpose. See
> [docs/rebrand/](docs/rebrand/PROGRESS.md) for the record and
> [BROKER-MIGRATION.md](docs/rebrand/BROKER-MIGRATION.md) for upgrading an
> existing install.

## Architecture

- **Prime** is the shared, capability-driven recovery engine: capture,
  verification, restore, repositories, deployment and the image-format
  services. Scout and Ranger are hosts that run it; neither forks it.
  - **Prime TUI** is the current console interface.
  - **Prime GUI** is planned; nothing exists yet.
- **Scout** is the lightweight, disposable Windows PE host, its build system
  and the WIM/ISO outputs. It captures a Windows source as-is (standard) and
  can capture a source the technician already generalized (pre-generalized;
  engine-level, no TUI entry yet). Scout never runs Sysprep.
- **Ranger** is planned: a persistent, full Windows VHDX host built from the
  user's own official Windows ISO, with optional removals and signed INF
  drivers. It will offer standard and pre-generalized capture plus automatic
  generalized capture, which runs Sysprep only on an isolated staged copy and
  never on the source. See the [product model](docs/product-model.md) and the
  [Ranger builder roadmap](docs/roadmap.md#user-configurable-ranger-vhdx-builder--planned);
  there is no implementation and no qualification yet.
- **Modes** are format providers. The two current modes are *Native DISM/WIM
  mode* and *Macrium Reflect 8 `.mrimg` mode*. They integrate differently today
  (DISM through the imaging provider interface, `.mrimg` through its own service
  family). No stable third-party mode SDK exists yet.

See [architecture](docs/architecture.md) for details.

Standalone recovery evidence is grouped under `EvacEvidence`, with subfolders
for analytics, restore diagnostics and VHDX diagnostics. Capture folders remain
at the top level. See [evidence storage](docs/evidence-storage.md).

### Contributing a mode

Modes are not yet a stable extension point. The provider interface is internal
and will change as the two existing modes are brought closer together. If you
want to add a format, open an issue to discuss it first rather than building
against the current interfaces. See [CONTRIBUTING.md](CONTRIBUTING.md) and the
[roadmap](docs/roadmap.md).

Scout's primary artifact is a WIM under `dist/`; bootable ISO generation is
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

## Current releases -- 2026-12-01

- **EVAC Builder 1.2.6:** Windows setup EXE and Builder-only MSI, with a prepared
  Chromium bundle and license notices. A native launcher avoids the initial
  PowerShell console, and healthy prerequisite details stay hidden. See the
  [Builder release](docs/releases/builder-v1.2.6.md) and
  [Windows qualification](docs/qualification/2026-12-01-builder-native-launcher.md).
- **Scout scripts 1.2.2.2:** an independently versioned release ZIP requiring
  Builder 1.2.4. It adds VHDX restore and stay/reboot/shutdown restore choices. Installed Builders verify the GitHub asset digest and per-file
  hashes, then ask Apply/Later. The first live activation and legacy writable-data
  migration passed; extended failure/concurrency qualification remains separate.
  See [Builder qualification](docs/qualification/builder-script-roots.md).
- **Recovery media:** build your own WIM/optional ISO with licensed local inputs.
  A Builder or script release does not establish new WinPE boot or hardware
  qualification. Exact older media records remain in the [roadmap](docs/roadmap.md).

Builder version comes from `build/BuilderVersion.psd1`; Scout version comes from
`launcher/config.psd1`. Releases are tags on `main`, with independent
`builder-v<version>` and `scout-v<version>` tags. A brief PowerShell console at
Builder startup is a limitation in 1.2.4; the 1.2.6 release addresses it.

Current capture surfaces include Windows-volume WIM capture and Windows/NTFS
offline used-space VHDX capture. WIM and supported Reflect 8 MRIMG restore have
separate qualified paths; an initial matching-capacity VHDX restore is implemented on the feature branch
and awaits WinPE/physical qualification. See
[VHDX scope and evidence](docs/vhdx-capture.md) and [restore scope](docs/vhdx-restore.md).

## Recovery workflow evidence -- 1.1.0 checkpoint, 2026-11-25

**1.1 adds Macrium MRIMG restore, a guarded disk-wipe tool and terminal polish**
to the existing native WIM capture/restore workflows. The operator reports
successful MRIMG restores over an existing disk and to a wiped disk, and a
successful laptop boot of candidate r5. The operator reports that an uncompressed capture
restored after automatic whole-disk rebuild on the laptop, and the restored
Windows installation booted successfully and allowed sign-in. See the
[release notes](docs/releases/v1.1.0.md), [changelog](CHANGELOG.md) and
[physical/native qualification record](docs/qualification/2026-11-25-raw-disk-release.md).
This is a tested path on specific equipment, not a guarantee for all hardware.

The Windows PowerShell 5.1 console interface groups capture, deployment, system
information and maintenance tools into submenus. Repository selectors search
connected storage automatically; repositories, images and targets are explicitly
selected explicitly. Repository/image and Restore target selectors use numbers;
some generalized-deployment and layout planning target fields still require
manual stable identities. Diagnostic PowerShell and Command Prompt remain available.

- **Capture:** choose a Windows NTFS source and a separate image repository;
  one review and approval cover capture, verification and gated publication.
  A Windows-volume image does not contain the original disk's other partitions.
- **Restore:** choose an empty Windows target, replace one Windows partition,
  or rebuild a selected disk with EFI/MSR/Windows partitions. Source integrity,
  expanded capacity and fresh disk identities are checked. Image application,
  boot-file creation and verification follow the approved preparation plan.
- **Macrium images:** Deployment > Restore Macrium Reflect Image restores
  a complete supported Reflect 8 GPT/512-byte `.mrimg` to one selected whole disk without Macrium
  software. It checks every block first, writes the partition table last and reads
  everything back. See [Macrium Reflect image restore](docs/macrium-reflect-image.md);
  the operator reports successful existing-disk and wiped-disk restores on
  hardware. Windows boot/sign-in for these MRIMG tests has not been separately reported.
- **Usability:** compact progress, wrapped errors and full-details paging,
  journals and analytics. Full verification is reused only within a protected
  restore attempt; a saved verification date alone never bypasses integrity checks.
- **Wipe Disk:** Maintenance & Tools offers a reviewed quick partition clear
  with one confirmation and post-rescan RAW verification. It does not zero every
  sector or securely erase an SSD. See [Wipe Disk](docs/disk-wipe.md).
- **Qualification:** the r3 candidate passed 18 artifact checks, exact-ISO VM
  boot and native RAW-disk layout execution with six separate layout checks.
  The subsequent physical restore-and-boot result is operator-reported; its
  report did not include an exact build identity or a new analytics dump.
  The operator also confirmed Windows sign-in after that restore and successful
  physical testing of the optional browser. On November 29 the operator also
  confirmed successful Maximum-compression capture and restore; its exact build,
  restore mode and subsequent Windows boot were not supplied. See the
  [operator update](docs/qualification/2026-11-29-operator-status.md).
- **Limits:** Windows boot after Maximum-compression restore, EFI creation/shrink while
  preserving an existing Windows target,
  and broader hardware coverage remain separate qualification cases. Genuine
  generalized-Windows deployment and VHDX Server-to-VM boot remain unqualified.
  Standalone Boot Repair and Bare-Metal Layout pages remain planning surfaces.
  Full-machine backup/recovery remains in development.

The 1.1.0 checkpoint was a **source release**. Build media using locally installed
Windows ADK/WinPE inputs. No generated Windows ISO/WIM, drivers or optional
third-party inputs are committed in Git. Builder installers separately include
the redistributable browser bundle with notices. The 1.1 media used
version 1.1.0 from the r5 behavior; candidate hardware results and exact-release
VM qualification are recorded separately in the release notes.
For historical evidence, the 1.0 source/configuration version does
not relabel the previously tested r3 ISO as a separately qualified binary.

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

## Command line

`launcher/evac.ps1` is the `evac` dispatcher. It has exactly two commands:

- `evac scan` takes a fresh, read-only storage inventory; add `-IncludeWindows`
  to also list existing offline Windows installations.
- `evac rollout` chooses a Native DISM/WIM restore, a generalized deployment or a
  Macrium Reflect 8 `.mrimg` restore (by number, or `-Mode Wim|Deployment|Mrimg`)
  and runs the same Prime TUI workflow as the console menus, so image-type
  restrictions, explicit target selection, review and confirmation are unchanged.

## Prerequisites

Cross-platform documentation and source checks run on Linux. Actual image
assembly requires a supported Windows build machine with a locally installed
Windows ADK and Windows PE add-on. The optional prerequisite setup downloads
pinned Microsoft bootstrapper files, verifies hashes/signatures, and presents
their licenses before installation. They are separate Microsoft software,
not bundled EVAC payloads. See
[prerequisite setup](docs/adk-prerequisite-setup.md).

Builder resolves its base WIM from the locally installed ADK/WinPE tree. CLI
callers can explicitly supply another licensed source WIM. The resolved source
is bound into the build plan and is never modified in place; a repository
`boot.wim` is never selected automatically.
Build commands resolve the canonical local ADK/WinPE tree; explicit root overrides
support nonstandard installations. The repository supplies no ADK packages.

```powershell
# Read-only validation; does not produce or copy an image.
$sourceWim = Read-Host 'Path to your source WIM'
./build/Test-ScoutBuildPrerequisite.ps1 `
    -SourceWim $sourceWim `
    -ImageIndex 1
```

The prerequisite command runs from an ordinary, unelevated Windows PowerShell
5.1 session once the [Scout elevation broker](broker/README.md) is installed
(one-time, elevated: `broker/Install-EvacScoutElevationBroker.ps1`), and
resolves the canonical ADK/WinPE tree itself; `copype.cmd` and
`MakeWinPEMedia.cmd` do not need to be on `PATH`. Supply `-AdkRoot` only for a
nonstandard ADK installation.

Generated artifacts belong under `dist/` and are never committed. The canonical
defaults are `dist/EVAC-Scout-<version>.wim` and, only when requested,
`dist/EVAC-Scout-<version>.iso`. New builds use `1.2.X`; minor revisions use
`1.2.X.Y`. Current Scout source is 1.2.2.2; the next full build is 1.2.3 (or
1.2.2.3 for a minor revision). Names have no date or `-rN` suffix. Set the version in
`launcher/config.psd1` before building. After
artifact verification and boot testing, deliver to explicitly chosen destinations
and compare copy hashes against the local artifacts. Preserve captured images,
analytics, qualification records and other rescue tools. The home-server/Ventoy
retention and moving instructions in the [roadmap](docs/roadmap.md#retention-and-delivery)
describe the owner's personal test setup, not a requirement for other users.

## Legal limitations

Project-authored source is licensed under GPL-3.0-or-later; see [LICENSE](LICENSE).
Microsoft Windows, Windows PE, the Windows ADK, the WinPE add-on, drivers, and
third-party technician tools have their own terms. Windows/ADK inputs, drivers
and proprietary recovery tools are not bundled or committed. The Builder's
reviewed redistributable Chromium bundle has its own license/notices in the
installer. Contributors must have the right to use every build input and
must not commit proprietary binaries, Windows images, credentials, recovery
keys, customer data, or generated artifacts.

EVAC is not affiliated with or endorsed by Paramount Software UK Ltd. Macrium
and Macrium Reflect are trademarks of their respective owner. EVAC is not
affiliated with or endorsed by Microsoft or Ventoy. Microsoft, Windows, Windows
PE and the Windows ADK are trademarks of Microsoft Corporation; Ventoy is a
trademark of its respective owner.

`.mrimg` support means reading and opening legacy backups for interoperability.
Only the Macrium Reflect 8 `.mrimg` format is legacy; Macrium Reflect itself is
an active product. See [format provenance](docs/FORMAT-PROVENANCE.md).

## Contributing and security

Read [CONTRIBUTING.md](CONTRIBUTING.md) before opening a change. Report
vulnerabilities according to [SECURITY.md](SECURITY.md), not in a public issue.

## Portable browser

An optional portable Chromium package can be included with `-ChromiumRoot`.
The console menu provides a launch action with an isolated temporary profile,
or an explicitly selected saved profile on a drive (created only on request;
bookmarks, history and settings persist, while sign-ins are expected to be lost
each boot and remain unconfirmed on hardware). The package is fully verified
once per session. Saved-profile persistence and DPAPI behavior across boots
remain unqualified. An optional source-built PDH adapter and explicit software
output now render a working browser window in the WinPE VM, including local
HTML/JavaScript and bounded HTTPS checks. The integrated image passed artifact,
boot, browser-menu and profile-cleanup checks. The operator reported successful
physical browser testing November 25. Downloads and saved-profile behavior still
need specific results; see the
[November 2 compatibility record](docs/qualification/2026-11-02-chromium-software-compatibility.md).
See [browser preparation, licensing and status](docs/portable-chromium.md).
