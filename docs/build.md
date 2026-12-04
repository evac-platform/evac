# Build design

## Builder shell and release script sets

`BuilderRoot` owns the window, Builder version, MSI updater, ADK setup and broker
installer. `ScriptSetRoot` owns media configuration, build entry points, profiles
and runtime payload. The window imports shell modules only. Inspection and builds
run in separate ordinary-user Windows PowerShell 5.1 processes. Builds receive
an explicit `-PlatformRoot`; payload modules are never imported into the window.

The 1.2.6 release adds `EVAC-Builder.exe`, compiled as a Windows GUI
executable with an `asInvoker` manifest. Installed shortcuts and setup's Open
Builder action use it. It resolves the fixed script beside its own executable,
starts inbox Windows PowerShell 5.1 with no console, STA, no profile and no
interactive console input, and does not accept alternate script arguments.
The child reconstructs its own Windows PowerShell module path instead of
inheriting PowerShell 7 paths. Normal startup does not request elevation.
The launcher drains both output streams for the UI lifetime and waits for exit;
nonzero exits or launch failures show an error and save a bounded stderr tail
under the user's `LocalAppData/EVAC/Logs`. Successful exits create no startup log.
The launcher is Builder shell code and is excluded from release script ZIPs.

Healthy prerequisite details are hidden from the window header. Missing ADK,
WinPE or build-helper prerequisites and inspection errors stay visible with
their setup actions; script version and update controls remain available.
MSI upgrades retain the fixed product UpgradeCode, remove the previous registered
Builder and recreate the common Start Menu shortcut for the selected install root.
They preserve downloaded script sets and existing work/output folders.

Browser/wireless discovery and writable work/output paths continue to use the
Builder installation or data root. They never derive from `ScriptSetRoot`.
Source checkouts use their local payload and do not automatically activate
release sets. Installed copies check on opening and before building. Check
failure, offline operation and Later retain the verified local set; the window
shows its script version. MSI updates remain independent.

Only published stable `scout-v<version>` release attachments named exactly
`EVAC-Scripts-<version>.zip` are accepted. The updater lists releases, validates
the official asset URL and requires GitHub's `sha256:` digest before parsing or
extracting the ZIP. The root `script-set.json` declares schema 1, Scout version,
minimum Builder version, source commit and each payload file's path, size and
SHA-256. It excludes itself; the archive digest authenticates it. Configuration,
manifest and tag versions must agree. Three-part script versions compare as
four parts with a zero revision; Builder versions remain three parts.

The ZIP contains tracked source files under `launcher/`, `src/`, `schemas/`,
`build/profiles/`, the build engine/validation/planning entry points and modules,
`build/ScriptSet.psd1`, `tools/Prepare-ScoutWlan.ps1` and `LICENSE`. The accepted
source extensions are ps1, psm1, psd1, cs, c, json and md. The precise allowlist
is `Test-ScoutScriptPayloadPath` in the shell-owned updater module. Builder UI,
version, MSI updater, ADK setup, release updater, installers, broker service and
bundled third-party tools are excluded. Unknown ZIP entries, aliases, traversal,
links, duplicate paths and size-limit violations are rejected.

The highest newer stable candidate is verified before offering Apply/Later.
An incompatible candidate is skipped, with the required Builder version shown.
Apply opens the installed shell-owned updater with UAC. That worker independently
re-fetches the exact release and verifies a fresh download into protected
staging. It does not execute downloaded scripts, accept arbitrary destinations,
or use the DISM broker. The broker's ten-operation allowlist is unchanged.

Sets live in `C:\ProgramData\EVAC\ScriptSets\sets`. Protected store/root ACLs
explicitly grant Administrators/SYSTEM full control and Users read/execute only.
Migration preserves existing data-child permissions before protecting the root,
including existing work/output content. Work, wireless and outputs subfolders
remain writable. Unsafe ownership, reparses or open writer handles cause refusal.
ACL migration uses pinned parent/child handles and temporarily scoped backup/
restore privileges for legacy SYSTEM-owned roots; it does not take ownership
of existing data. A pre-existing writable cache or legacy parent rights broader
than Modify require administrator repair rather than automatic trust.
MSI install/repair and consented activation use the same validated migration.
The MSI carries its initializer and controller source in an embedded executable,
not an installed or writable script path. It creates protected storage and the
writable data subfolders without LockPermissions entries on legacy paths. Its
PowerShell compiler uses a private temporary directory. An unsafe store is
never loaded. MSI packaging references the installed Windows PowerShell 5.1
assembly and .NET Framework compiler; neither OS component is redistributed.

A complete verified version directory is published before atomically replacing
`state.json`, which records current and one previous set. A backup state handles
interrupted replacement. Startup verifies current, then previous, then the
installed baseline; a newer installed baseline takes precedence over an older
downloaded set. Staging/uncommitted directories are never selected. The updater
can retry an interrupted publication only after another Apply decision, a fresh
official download and complete re-verification of the existing directory.
Each window
holds a read lease on its selected set. An update that would prune a leased
older set is refused until that window closes. Cleanup follows state commit.

Package from a clean committed tree using:

```powershell
./installer/Build-EvacScriptSet.ps1
```

HEAD must be the matching `scout-v<version>` tag on a commit contained in local
`main` or `origin/main`. Refresh refs before release packaging. The script archives
committed bytes and adds the manifest, writing to ignored `dist/`. It never
publishes or downloads branches. Attach the ZIP to the published release; clients
require GitHub's resulting asset digest. No proprietary inputs or bundles enter
this archive. Set `build/ScriptSet.psd1` MinimumBuilderVersion when contracts change.

Windows acceptance and the 1.1.x writable-folder upgrade gate are recorded in
[Builder root qualification](qualification/builder-script-roots.md).

## Prebuilt native assemblies

During image assembly, after the runtime payload is copied into the mounted image,
`build/New-ScoutNativeAssembly.ps1` runs under Windows PowerShell 5.1 and compiles each C#
helper listed in the catalog in `src/Core/Native/Prime.Native.psm1` into
`src/<Module>/native/Prime.Native.<Name>.dll` with a `.manifest` recording the SHA-256 of the DLL
and of every source file. These files exist only inside the built image (the folder is git-ignored).
At runtime `Initialize-PrimeNativeAssembly` loads a DLL only when the manifest, the DLL bytes and
all source hashes match; otherwise it compiles the shipped sources in memory as before, so a
missing, stale or tampered DLL costs speed only. A failed prebuild logs a warning and does not
fail the build. Adding a new C# helper means adding it to the catalog and calling
`Initialize-PrimeNativeAssembly` instead of `Add-Type`. Boot qualification of a built ISO should
confirm the first VHDX/MRIMG operation no longer pauses to compile.

Prebuilt helpers: VHDX capture, VHDX restore, the Macrium reader, the restore image read lease,
the volume flag query and the GPT layout reader (all under `src/`), plus the launcher console
helper (`launcher/native/`, verified by its own loader in `launcher/ConsoleHost.ps1` because it
runs before any platform module loads). The runtime tests assert no runtime module still calls
`Add-Type` directly.

## Build numbers and filenames

Future media use `EVAC-Scout-1.2.X.wim` and `.iso`. Increment X for a new build;
small revisions of that build append Y, for example `EVAC-Scout-1.2.0.1.iso`.
The current Scout source version is **1.3.0** (release `scout-v1.3.0`,
minimum Builder 1.2.7). The Builder 1.2.8 installer includes this baseline;
older Builders keep their compatible script set until upgraded.
Qualification media have used **1.2.2**, **1.2.2.1** and **1.2.2.2**; see the
[VHDX progress fix qualification](qualification/2026-12-02-vhdx-progress-overflow.md)
and the [restore power action check](qualification/2026-12-02-restore-power-actions-vm.md).
1.2.2.2 carries VHDX restore and the restore completion power choices
(stay/reboot/shutdown). Scout 1.3.0 adds the WinPE taskbar, Explorer++,
console refinements and VHDX I/O improvements.
Update `Platform.Version` in
`launcher/config.psd1` to the next unused version before assembling media;
planning/review does not increment it. Builder default media names and CLI
default output paths use this configured version.

EVAC Builder has its own version in `build/BuilderVersion.psd1` (currently
**1.2.8**, three parts only).
It names `EVAC-Builder-<version>-x64.msi`, the
setup EXE, the `builder-v<version>` release tag and the window title, and it is
bumped only for Builder releases, independently of `Platform.Version`. Runtime/provenance version and artifact
names must agree. Dates remain in provenance and qualification records, and
historical media retain their original names. Do not append a date or `-rN`.

## 1.0 source release -- 2026-11-25

At that historical checkpoint the configuration version was 1.0.0. Builds require your
own local ADK/WinPE installation and licensed inputs; that source release contained no Windows media. Current Builder releases
separately distribute reviewed redistributable installer/browser payloads. The preceding `WinPE-Recovery-20261125-r3` ISO passed 18
artifact checks, exact-ISO VM boot and native RAW-disk layout execution and
verification. The 1.0 version-label change does not constitute a new binary
qualification. See [release notes](releases/v1.0.0.md) and the
[r3 qualification record](qualification/2026-11-25-raw-disk-release.md).
The dated candidate notes below preserve historical evidence.

The 2026-11-04 [VHDX capture capability](vhdx-capture.md) adds the local ADK's
WinPE-SecureStartup base and en-US packages after the existing PowerShell/storage
baseline (14 CABs total). No ADK or Windows binary is redistributed in source.
The amd64 inbox VirtDisk interop helper is source-only C#, compiled in memory
by WinPE's .NET. WIM remains primary and ISO remains opt-in.

## Historical candidate evidence -- through 2026-11-06

These dated records describe earlier media and the owner's personal lab.
Their old delivery/pending statements do not override current instructions.
Current source/Builder versions are above; newer retained media status is in
[the roadmap](roadmap.md).

`WinPE-Recovery-VHDX-20261106-r5` was built from clean `ec7a563`. All 18
artifact checks passed. The exact ISO booted and completed option 18 Used space
on the GPT fixture. The home-server ISO copy is hash-verified and r3 is the
retained fallback. Ventoy delivery awaits USB reconnection.

Updated 2026-11-04: corrected candidate `WinPE-Recovery-VHDX-20261104-r2`
was built from clean `6a0e257` and passes all 18 artifact checks and exact-ISO
boot testing. On November 5, option 18 on the exact r2 ISO completed native
GPT/MBR capture, full logical comparison, source restoration and publication.
The earlier attempt ran out of host storage. Its partial staging is preserved.
Current r2 and previous r1 ISO-only Desktop copies are hash-verified. USB delivery
and cleanup await verified Ventoy reconnection; obsolete local builds need manual
cleanup.
See the [current qualification record](qualification/2026-11-04-vhdx-capture.md);
the following paragraphs retain earlier browser/restore qualification evidence.

Updated 2026-11-02: `WinPE-Recovery-Chromium-20261102-r1`, from clean `766a101`,
passed 18 artifact checks and native VM boot/browser-menu/profile-cleanup checks.
Its Desktop ISO is hash-verified. OverwriteRestore-20261020-r3 is the fallback;
USB delivery is pending reconnection. Downloads and physical browser testing
remain unqualified. See the
[browser qualification record](qualification/2026-11-02-chromium-software-compatibility.md).
The paragraph below preserves the previous candidate's restore evidence.

`WinPE-Recovery-OverwriteRestore-20261020-r3` was built from clean `12dd4fd`,
passed 18 artifact checks and booted in the disposable UEFI VM. Both overwrite
restore modes passed native integration using a synthetic WinPE fixture;
restored real-Windows boot remains outstanding. See the
[qualification record](qualification/2026-10-20-restore-overwrite-vm.md).
The October 6/12 records below describe earlier candidates, not the latest
implementation or delivery status.

Operators choose output/delivery locations and verify copied hashes. The
home-server/Ventoy moving and retention rules are only the owner's personal
workflow; see [retention and delivery](roadmap.md#retention-and-delivery).
Disconnected USB is not a pending task, and unrelated data must be preserved.

## Earlier candidate evidence

The Deployment TUI candidate built on 2026-10-06 adds guarded empty-target
execution and separate structural verification. Unit tests, artifact checks,
WinPE confirmation cancellation, and standard ISO boot are recorded in its
[qualification record](qualification/2026-10-06-deployment-tui-vm.md).
Real generalized-image application and Windows boot remain unqualified.

The Capture and Publish TUI candidate built on 2026-10-06 passed independent artifact
verification, standard ISO boot, embedded runtime qualification, and a bounded
native synthetic capture, evidence recording, and publication in the disposable WinPE VM. Exact hashes and
scope are retained in the
[qualification record](qualification/2026-10-06-capture-publish-tui-vm.md).

## The Scout elevation broker

Every DISM operation the build layer needs -- mounting, servicing, and even
read-only image inspection -- requires an elevated Windows session, which
normally means a UAC prompt for every test build. `build/*.psm1` avoids that
by routing all of it through the EVAC Scout elevation broker: a small,
allowlisted service that runs as SYSTEM via an on-demand scheduled task and
performs a fixed set of operations on behalf of an unelevated caller. See
[`broker/README.md`](../broker/README.md) for what it does, its security
model, and the one-time install step
(`broker/Install-EvacScoutElevationBroker.ps1`, run elevated once per build
host). `build/Scout.BuildElevationBroker.psm1` is the build layer's only
dependency on it, translating its raw `dism.exe` output back into the same
shape the rest of `build/*.psm1` already expected from native
`Get-WindowsImage`/`Get-WindowsPackage` cmdlets.

Once installed, every command below runs from an ordinary, unelevated
Windows PowerShell 5.1 session for normal image builds. Installing/updating the
Builder, prerequisites or script sets still requests administrator consent.

## EVAC Builder window

`build/Start-EvacBuilder.ps1` is the Windows Builder UI. It resolves the local
ADK/WinPE source, lets the operator select output names/options, checks for a
new script release and starts the selected build entry point in an unelevated
child process. It imports no downloaded payload modules into the window.

- **Review plan** runs without `-ConfirmBuild`; **Build** reviews/approves the
  confirmed build. WIM is primary and the ISO checkbox is opt-in.
- Browser/wireless checkboxes use Builder/data-root packages. Installed Chromium
  is under `bundles/portable-chromium`; source checkouts use their prepared local
  bundle. Wireless preparation uses the user's own licensed Windows files and
  the writable data root. Neither path comes from a downloaded script set.
- **Copy ISO to USB** copies media files to an explicitly selected, already
  formatted FAT32 USB drive. It refuses system/non-USB/unsupported filesystems,
  never formats or partitions, and can overwrite matching filenames. Using
  Ventoy instead is an operator choice, not an EVAC delivery requirement.
- **Set up ADK and WinPE** downloads pinned Microsoft bootstrappers, verifies
  their hashes/signatures and displays the original license before installation.
  A mismatched ADK/WinPE version requires an explicit replacement decision.
  Manual Microsoft download/installer fallback and ADK-folder selection remain
  available. See [prerequisite setup](adk-prerequisite-setup.md).
- Builder MSI updates and script Apply/Later are separate operations. The
  completion timer stops while the script offer/elevation UI is open; polling
  resumes only for its accepted Apply worker. Later retains the local set.

Normal builds run in Windows PowerShell 5.1 using the fixed DISM helper. A brief
PowerShell console may appear before the 1.2.4 UI; the native 1.2.6 release
addresses that startup behavior without changing the UI implementation.
See [qualification](qualification/builder-script-roots.md) for exact test results.

## EVAC Builder installer (MSI)

`installer/Build-EvacMsi.ps1` builds `dist/EVAC-Builder-<version>-x64.msi` (version from
`build/BuilderVersion.psd1`) with the
WiX 3.14 command-line tools. It is a local build; nothing is installed,
published or uploaded. The MSI installs, per machine, under
`C:\Program Files\EVAC`:

- the Builder window, build scripts, runtime source, launcher, schemas, the
  elevation broker scripts (not the Hyper-V test broker) and the wireless prepare script;
- the prepared portable browser bundle under `bundles\portable-chromium`, with its
  license and third-party notice files (see the reviewed bundle provenance in
  [portable browser](portable-chromium.md));
- a Start Menu shortcut, **EVAC Builder**, and the work folder
  `C:\ProgramData\EVAC`. The root and script store are protected read/execute
  for Users; work, output and wireless data subfolders remain writable.

It never contains the Windows ADK, the WinPE add-on, a WIM/ISO or the wireless
package (Microsoft binaries each user prepares from their own Windows files). In
the installed copy the Builder keeps its workspace and any wireless package
under `C:\ProgramData\EVAC` and writes finished files to the folder you choose.
Its **Install build helper...** button runs the broker installer once, after
Windows asks for administrator approval. Installed brokers must be updated (re-run
that installer) to pick up the `C:\ProgramData\EVAC` allowlist entry.

Build from a clean committed tree (`-AllowDirtyTree` is for trials only):

```powershell
powershell.exe -NoProfile -File .\installer\Build-EvacMsi.ps1 -WixRoot .\work\tools\wix314
```

WiX is not bundled or downloaded by the script. The 3.14.1 binaries zip used for
the first build came from the official WiX 3.14.1 release
(`wix314-binaries.zip`, SHA-256
`6ac824e1642d6f7277d0ed7ea09411a508f6116ba6fae0aa5f2c7daa2ff43d31`). The MSI is
unsigned (code signing is a separate decision).

Release build (2026-11-29, branch `release/1.1`, commit
`ebbc56c209e968e159ce4782c0e8a32fef5b0fba`, clean tree):
`dist/EVAC-Builder-1.1.0-x64.msi`, 148,203,121 bytes, SHA-256
`ddf1943dfaa906e757581387b3e63adab16294fa55e38c1750194796014d09b1`, 197 files,
platform version 1.1.0. It contains none of the 1.1.1 development work on `main`.
Checked by an administrative extract (no install): product properties, no
images, wireless or diagnostics files, the browser bundle byte-identical to the
prepared one, and the bundled-browser notice present. An earlier build of the
same installer from `main` was installed on a test PC and produced a valid
WIM and ISO through the updated broker; this release build has not itself been
installed or booted. The MSI is unsigned.

## Current state

`build/Test-ScoutBuildPrerequisite.ps1` is the canonical read-only preflight.
It accepts an explicit operator-supplied WIM, verifies its hash and selected
image index, and checks Windows PowerShell 5.1, Windows, the elevation broker
(or an elevated session), the pinned ADK version, the matching WinPE add-on,
the AMD64 base image, ADK tools, and optional-component CABs. It prints a
concise PASS/FAIL report by default and supports JSON evidence with
`-AsJson`. `build/Build.ps1` remains a validation-only compatibility entry.

JSON output uses the versioned
[`build-environment-qualification` schema](../schemas/build-environment-qualification.schema.json).

```powershell
$sourceWim = Read-Host 'Path to your source WIM'
./build/Test-ScoutBuildPrerequisite.ps1 `
    -SourceWim $sourceWim `
    -ImageIndex 1

# Retain structured qualification evidence at an explicit destination.
./build/Test-ScoutBuildPrerequisite.ps1 `
    -SourceWim $sourceWim `
    -ImageIndex 1 `
    -AsJson | Set-Content -LiteralPath C:\Qualification\environment.json
```

The default ADK root is
`%ProgramFiles(x86)%\Windows Kits\10\Assessment and Deployment Kit`. Supply
`-AdkRoot` for a nonstandard installation. The project resolves
`Windows Preinstallation Environment\copype.cmd`, `MakeWinPEMedia.cmd`,
`amd64\en-us\winpe.wim`, and `amd64\WinPE_OCs` beneath that root directly.
Neither command must be on `PATH`. An unelevated Windows PowerShell 5.1
session is supported once the elevation broker is installed (see above); the
Deployment and Imaging Tools Environment shortcut is not required.
`-OptionalComponentRoot` remains an explicit override, but it does not relax
the pinned profile or ADK-version checks.

There is intentionally no default `boot.wim`. A user may keep the input inside
or outside the repository, but must select it explicitly. Planning, preflight,
and execution treat it as immutable.

`build/New-ScoutBuildPlan.ps1` is cross-platform and read-only. Given an
explicit source WIM and image index, it hashes the source and describes staging,
mount, payload, output, and optional ISO actions without performing them. A plan
is not approval to execute and cannot be used to infer a storage target.

```powershell
$ocRoot = Read-Host 'Path to the matching amd64 WinPE_OCs directory'
./build/New-ScoutBuildPlan.ps1 `
    -SourceWim $sourceWim `
    -ImageIndex 1 `
    -OptionalComponentRoot $ocRoot
```

PowerShell is mandatory core infrastructure for every supported official
build. There is no switch to disable it. The default repository profile is
`build/profiles/EVAC-Scout.amd64.psd1`. It targets patched ADK
`10.1.26100.9457`, AMD64 Windows PE build `10.0.26100`, and `en-US`. The ordered
package set is WMI, NetFX, Scripting, PowerShell, DismCmdlets, and StorageWMI,
with each neutral CAB immediately followed by its matching language CAB. The
builder independently enforces this complete list, pairing, and order, so a
profile cannot silently remove PowerShell or one of its dependencies. The
profile and every resolved CAB are hashed. See
[ADR 0001](decisions/0001-supported-winpe-build-profile.md).

Read-only planning may omit `-OptionalComponentRoot`. Preflight and execution
derive it from the ADK root when omitted. Additional `-OptionalComponentPath`
values are explicit supplemental packages installed after the required profile
packages.

`build/Invoke-ScoutBuild.ps1` is the guarded Windows-only executor. Its WIM
and opt-in ISO paths have mocked unit coverage and have passed Windows/ADK
integration plus disposable UEFI VM boot qualification. Normal execution
requires the Scout elevation broker client
(or an elevated session), a validated image index, an unchanged source hash,
and the explicit `-ConfirmBuild` switch. Existing output replacement
additionally requires `-AllowOutputReplacement`.

```powershell
# Review every mutation without changing anything.
./build/Invoke-ScoutBuild.ps1 `
    -SourceWim $sourceWim `
    -ImageIndex 1 `
    -WhatIf

# Run only after reviewing the plan above on an isolated Windows build host.
./build/Invoke-ScoutBuild.ps1 `
    -SourceWim $sourceWim `
    -ImageIndex 1 `
    -ConfirmBuild

# Also publish bootable ADK media while keeping the WIM as the primary artifact.
./build/Invoke-ScoutBuild.ps1 `
    -SourceWim $sourceWim `
    -ImageIndex 1 `
    -IncludeIso `
    -OutputIso ./dist/EVAC-Scout.iso `
    -ConfirmBuild
```

Confirmed execution repeats preflight before creating the workspace. Preflight
requires every neutral and selected-language CAB and validates package identity,
architecture, language, and profile/image version compatibility. The executor
then creates a marked workspace, copies the source WIM, verifies the
copy, and mounts only that copy. Before installing the first profile package,
it checks every DISM package identity, architecture, language, and version
against the selected WIM and profile. It then adds the explicitly supplied
components, copies the project payload, and generates `startnet.cmd` using
`%SystemDrive%` rather than a fixed drive letter. Before committing, it verifies
that every required package is actually in `Installed` state, and checks the
offline `powershell.exe`, Storage module, DISM module, launcher, every planned
module directory, and exact generated startup content. It then commits and verifies the
staged WIM and writes the primary WIM plus provenance. When ISO output is
explicitly requested, it stages the matching ADK media and boot files while the
candidate is mounted, places the committed candidate at `sources\boot.wim`,
runs the resolved `MakeWinPEMedia.cmd`, verifies the ISO hash, and publishes it
atomically beside the WIM. The executor removes only a workspace whose marker
matches the current plan. Failures discard a mounted image before cleanup; if
discard fails, the workspace is preserved for manual recovery.

After a build, verify the generated WIM and provenance independently:

```powershell
./build/Test-ScoutBuildArtifact.ps1 `
    -OutputWim ./dist/EVAC-Scout.wim `
    -SourceWim $sourceWim `
    -BuildProfilePath ./build/profiles/EVAC-Scout.amd64.psd1
```

The verifier checks the provenance schema and output SHA-256. New builds use
schema 1.3 and record the platform version, full Git commit when available,
runtime payload path/size/SHA-256 records, profile ID, ADK target, architecture,
language, profile version/SHA-256, resolved required-package identities/hashes,
and plugin identities (currently empty). Git provenance also distinguishes
modified tracked files from untracked files and retains a bounded changed-path
list, so a dirty qualification build explains why it is dirty. The embedded
WinPE version is the full selected image version rather than a profile prefix.
Schemas 1.0 through 1.2 remain readable. If explicit
source and profile files are provided, the verifier checks both hashes. When
`Get-WindowsImage` is available, it confirms the recorded index is inspectable.

The opt-in Windows integration harness is
`tests/integration/Invoke-ScoutImageBuildIntegration.ps1`. It requires an
existing disposable directory carrying the exact documented marker, keeps the
source WIM outside that directory, performs preflight, and requires
`-ConfirmIntegrationRun`. See `tests/integration/README.md` for usage. It is not
part of ordinary CI; exact completed runs are retained under
`docs/qualification/`.

The pinned Windows host environment has passed the read-only prerequisite
check against the installed ADK AMD64 `en-US` base WIM. The primary WIM path
has passed staged assembly and artifact verification, and the opt-in ISO path
has produced a candidate that booted to the recovery TUI in the disposable
Generation 2 qualification VM. Claims remain limited to the retained exact
candidate evidence.

## Intended Windows-only pipeline

The operator will install a supported Windows ADK and Windows PE add-on locally.
The guarded executor implements these steps:

1. validate Windows, elevation, the selected WIM, profile, local ADK packages,
   and free space;
2. copy an ADK-provided base image into an isolated working directory;
3. mount the copy, validate CAB metadata, add packages in deterministic order,
   and query the mounted image to prove every mandatory package is installed;
4. copy the canonical `src/` runtime, launcher, and approved plugin payloads;
5. configure startup, validate content, and safely unmount;
6. write `dist/EVAC-Scout-<version>.wim` as the primary artifact; and
7. optionally write `dist/EVAC-Scout-<version>.iso` when explicitly requested.

The image pipeline never modifies source media in place or downloads build
inputs. The separate consented prerequisite setup downloads/verifies Microsoft
bootstrappers and installs the local ADK/WinPE before assembly. Intermediate and
output directories are ignored by Git.

## Development versus image assembly

Documentation checks, repository-policy checks, and PowerShell parsing can run
on Linux CI using PowerShell Core for syntax validation. Pester compatibility
tests can run without ADK where behavior is mocked. Image assembly, DISM
integration, Windows PowerShell 5.1 validation, and boot tests require Windows.
Package/preflight validation proves that the selected inputs satisfy the pinned
contract. Mounted-image validation proves DISM package state and expected
offline files. Neither proves that cmdlets execute after boot; that evidence
comes only from the booted runtime qualification described in
[`../tests/qualification/README.md`](../tests/qualification/README.md).

Expected local outputs are the WIM, its SHA-256, provenance JSON, and an optional
ISO under ignored `dist/`. Official source releases contain only redistributable
project-owned material. They must not contain WinPE/ADK binaries, CABs, mounted
images, recovery images, imported drivers, credentials, or build workspaces.
WIM remains primary and ISO remains opt-in.

Build execution performs a conservative free-space preflight and emits the WIM,
provenance JSON, and a conventional `.sha256` sidecar. Each output is first
written to an adjacent unique temporary file and hash-checked where applicable,
then published with same-filesystem atomic rename or replacement. Runtime files
are hashed during planning, revalidated before execution and after injection,
and recorded in provenance. `build-provenance.json` is embedded with platform,
Git, timestamp, profile, architecture, ADK, required-package, runtime-payload,
and plugin identity data for future About/System Information consumers.

Preflight detects a registered image at the planned mount path but never cleans
it automatically. It stops with exact-path discard guidance for technician
review. The plan marker, staged-copy rule, source/output hashes, package
validation, and cleanup preservation remain mandatory. Retained Level 2
Windows/ADK and disposable-VM evidence applies only to the exact candidates
recorded under `docs/qualification/`.

### Capture update (2026-10-11)

The Capture page displays one review of the selected Windows source and stable
identities, repository, staging writes (including disk-backed DISM scratch and
diagnostics), verification/checksum/evidence writes, and final publication path.
One affirmative `Y` or `yes` starts the sequence; other input cancels before
capture. No exact phrase needs to be typed by the technician.

Shared services still enforce content-bound challenges, fresh storage identity
validation, immutable plans and checkpoint journals. The TUI uses those service
challenges internally only within the approved capture sequence. Verification,
evidence and publication plans must match the approved capture operation,
ImageSetId, repository and paths. Verification must pass before evidence is
recorded, and evidence must succeed before publication. Failures stop the
sequence and preserve staging without retry. No approval or challenge is saved
in TUI state. DISM uses scratch storage and a persistent native log beneath the
owned staging directory. Capture failures also retain `capture-failure.json`
and show technical details in the result and analytics history.

Automatic boot time sync update (2026-10-11): networking module initialization performs SNTP
immediately when a network is detected and retries one
failed lookup. Validated large date offsets are allowed without a menu action.
Offline or unreachable time servers leave timestamps untrusted and recovery
continues. Included and native-qualified in CaptureReady; see
docs/qualification/2026-10-11-capture-ready.md.

Eastern timezone default (2026-10-11): the boot profile uses Windows timezone
Eastern Standard Time with normal DST rules. One unambiguous offline Windows
timezone corrects that default when different, independently of network UTC
synchronization. When there is no single offline Windows installation, the zone the
network reports for the connection is used instead (2026-10-14): a bounded HTTPS
lookup against a public IP-location service (`ipwho.is`, then `ipinfo.io`) returns an
IANA zone that is mapped to a Windows zone from a built-in table. The service sees only
the connection's public IP address, nothing from this machine, and nothing is logged.
Priority is offline Windows, then network location, then the Eastern default, which
also applies when the lookup is disabled (`NetworkTimeZoneLookupEnabled`), fails, or
reports an unmapped zone. Home shows `Zone source`. Timezone selection never derives or
sets UTC. Included and native-qualified in CaptureReady (offline and default rules);
the network lookup is included in later NetZone/OverwriteRestore builds,
but its distinct timezone-selection behavior still needs retained evidence.

CaptureReady includes capture priority selection with Speed as the TUI default. See docs/capture-priority.md.
CaptureReady includes inspection elapsed-time heartbeats and measured hash progress. See docs/capture-progress.md; Native WinPE qualification passed.


## Combined capture and restore candidate (2026-10-12)

The 2026-10-12 CaptureRestore candidate combined CaptureReady improvements
with repository discovery and prepared-target volume restore. Its recorded
Desktop/USB requests were historical personal-lab delivery instructions, not
current obligations or product defaults.

## Optional experimental Wi-Fi package

`-WlanRoot` accepts a package prepared by `tools/Prepare-ScoutWlan.ps1` from
a licensed Windows install (ignored `work/` only; not redistributable). It is
hashed into the payload like the browser. See [Wi-Fi support](wlan-support.md).

## Optional portable Chromium

Build planning and assembly accept `-ChromiumRoot` for an explicitly prepared,
hash-verified portable package. Its files are included in payload capacity and
provenance checks; default images remain browser-free. See
[browser preparation and qualification](portable-chromium.md).

## Optional Wi-Fi source

Builder Wi-Fi and CLI `-IncludeWifi` default off. Opt-in uses registered local
WinRE through the fixed MSI source helper through the admin-enrolled Scout broker, then the normal
hashed disposable-copy ADK servicing flow. Review requests no source preparation.
Architecture, language and ADK compatibility remain mandatory; unsupported
WinRE fails clearly. Explorer++ and the default ADK build are unchanged.
The mounted copy's original shell is suppressed through the fixed startup
operation, and signed native WLAN files are required before publication.
See [Wi-Fi support](wlan-support.md) for security and pending Windows checks.
