# Build design

## 1.0 source release -- 2026-11-25

The platform configuration version is 1.0.0. Build instructions require your
own local ADK/WinPE installation and licensed inputs; GitHub releases contain
project source only. The preceding `WinPE-Recovery-20261125-r3` ISO passed 18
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

## Latest recorded candidate -- updated 2026-11-06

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

Test only the latest build. After replacement artifact verification and boot
testing, retain one previous fallback in local `dist/` and on Ventoy.
Local `dist/` retains WIM/ISO and checksum/provenance sidecars. The home-server
mount and Ventoy receive ISO files only. Verify the share mapping and compare
each copy's hash against `dist/`. Keep the latest verified ISO in the share
root and move superseded ISOs into `WinPE Recovery - Old Builds`.
Verify USB identity and replacement hash before older-platform cleanup. Preserve
captures, analytics, qualification records and other rescue tools. See
[retention and delivery](roadmap.md#retention-and-delivery); a disconnected USB
remains pending rather than assumed delivered.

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

## The WinPE elevation broker

Every DISM operation the build layer needs -- mounting, servicing, and even
read-only image inspection -- requires an elevated Windows session, which
normally means a UAC prompt for every test build. `build/*.psm1` avoids that
by routing all of it through the Codex WinPE elevation broker: a small,
allowlisted service that runs as SYSTEM via an on-demand scheduled task and
performs a fixed set of operations on behalf of an unelevated caller. See
[`broker/README.md`](../broker/README.md) for what it does, its security
model, and the one-time install step
(`broker/Install-CodexWinPEElevationBroker.ps1`, run elevated once per build
host). `build/Recovery.BuildElevationBroker.psm1` is the build layer's only
dependency on it, translating its raw `dism.exe` output back into the same
shape the rest of `build/*.psm1` already expected from native
`Get-WindowsImage`/`Get-WindowsPackage` cmdlets.

Once installed, every command below runs from an ordinary, unelevated
Windows PowerShell 5.1 session -- no further UAC prompts.

## Current state

`build/Test-RecoveryBuildPrerequisite.ps1` is the canonical read-only preflight.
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
./build/Test-RecoveryBuildPrerequisite.ps1 `
    -SourceWim $sourceWim `
    -ImageIndex 1

# Retain structured qualification evidence at an explicit destination.
./build/Test-RecoveryBuildPrerequisite.ps1 `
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

`build/New-RecoveryBuildPlan.ps1` is cross-platform and read-only. Given an
explicit source WIM and image index, it hashes the source and describes staging,
mount, payload, output, and optional ISO actions without performing them. A plan
is not approval to execute and cannot be used to infer a storage target.

```powershell
$ocRoot = Read-Host 'Path to the matching amd64 WinPE_OCs directory'
./build/New-RecoveryBuildPlan.ps1 `
    -SourceWim $sourceWim `
    -ImageIndex 1 `
    -OptionalComponentRoot $ocRoot
```

PowerShell is mandatory core infrastructure for every supported official
build. There is no switch to disable it. The default repository profile is
`build/profiles/WinPE-Recovery.amd64.psd1`. It targets patched ADK
`10.1.26100.2454`, AMD64 Windows PE build `10.0.26100`, and `en-US`. The ordered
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

`build/Invoke-RecoveryBuild.ps1` is the guarded Windows-only executor. Its WIM
and opt-in ISO paths have mocked unit coverage and have passed Windows/ADK
integration plus disposable UEFI VM boot qualification. Normal execution
requires the WinPE elevation broker client
(or an elevated session), a validated image index, an unchanged source hash,
and the explicit `-ConfirmBuild` switch. Existing output replacement
additionally requires `-AllowOutputReplacement`.

```powershell
# Review every mutation without changing anything.
./build/Invoke-RecoveryBuild.ps1 `
    -SourceWim $sourceWim `
    -ImageIndex 1 `
    -WhatIf

# Run only after reviewing the plan above on an isolated Windows build host.
./build/Invoke-RecoveryBuild.ps1 `
    -SourceWim $sourceWim `
    -ImageIndex 1 `
    -ConfirmBuild

# Also publish bootable ADK media while keeping the WIM as the primary artifact.
./build/Invoke-RecoveryBuild.ps1 `
    -SourceWim $sourceWim `
    -ImageIndex 1 `
    -IncludeIso `
    -OutputIso ./dist/WinPE-Recovery.iso `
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
./build/Test-RecoveryBuildArtifact.ps1 `
    -OutputWim ./dist/WinPE-Recovery.wim `
    -SourceWim $sourceWim `
    -BuildProfilePath ./build/profiles/WinPE-Recovery.amd64.psd1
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
`tests/integration/Invoke-RecoveryImageBuildIntegration.ps1`. It requires an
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
6. write `dist/WinPE-Recovery.wim` as the primary artifact; and
7. optionally write `dist/WinPE-Recovery.iso` only when explicitly requested.

The pipeline never modifies source media in place or automatically downloads
ADK, WinPE, drivers, Windows images, or third-party binaries. Intermediate and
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

The 2026-10-12 CaptureRestore candidate combines CaptureReady improvements with automatic repository discovery and prepared-target Windows volume restore. It is intended for joint capture/restore qualification. Desktop delivery is requested while Ventoy is disconnected; USB copy and old USB artifact cleanup remain pending.

## Optional experimental Wi-Fi package

`-WlanRoot` accepts a package prepared by `tools/Prepare-RecoveryWlan.ps1` from
a licensed Windows install (ignored `work/` only; not redistributable). It is
hashed into the payload like the browser. See [Wi-Fi support](wlan-support.md).

## Optional portable Chromium

Build planning and assembly accept `-ChromiumRoot` for an explicitly prepared,
hash-verified portable package. Its files are included in payload capacity and
provenance checks; default images remain browser-free. See
[browser preparation and qualification](portable-chromium.md).
