# Build design

## Current state

`build/Test-RecoveryBuildPrerequisite.ps1` is the canonical read-only preflight.
It accepts an explicit operator-supplied WIM, verifies its hash and selected
image index, and checks Windows PowerShell 5.1, Windows, elevation, native DISM
commands, the pinned ADK version, the matching WinPE add-on, the AMD64 base
image, ADK tools, and optional-component CABs. It prints a concise PASS/FAIL
report by default and supports JSON evidence with `-AsJson`. `build/Build.ps1`
remains a validation-only compatibility entry.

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
Neither command must be on `PATH`. A normal elevated Windows PowerShell 5.1
session is supported; the Deployment and Imaging Tools Environment shortcut is
not required. `-OptionalComponentRoot` remains an explicit override, but it
does not relax the pinned profile or ADK-version checks.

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

The servicing host is part of this pin. Use an elevated Windows PowerShell 5.1
host whose servicing stack is Windows `10.0.26100.x` (Windows 11 24H2/25H2),
alongside the matching ADK and WinPE add-on. A newer host build is not assumed
to be compatible with this offline-provider operation: on Windows `10.0.26200.x`
the ADK `10.0.26100.x` provider may fail to attach during `/Add-Package`.
The repository preflight records the host and tool versions so an unsupported
host is visible before an integration build is attempted.

Read-only planning may omit `-OptionalComponentRoot`. Preflight and execution
derive it from the ADK root when omitted. Additional `-OptionalComponentPath`
values are explicit supplemental packages installed after the required profile
packages.

`build/Invoke-RecoveryBuild.ps1` is the guarded Windows-only executor. It has
mocked unit coverage but has not yet passed Windows/ADK integration or boot
qualification. Normal execution requires elevation, a validated image index,
an unchanged source hash, native DISM PowerShell commands, and the explicit
`-ConfirmBuild` switch. Existing output replacement additionally requires
`-AllowOutputReplacement`.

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
staged WIM, writes the primary WIM plus provenance, and removes only a workspace
whose marker matches the current plan. Failures discard a mounted image before
cleanup; if discard fails, the workspace is preserved for manual recovery.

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
and plugin identities (currently empty). Schemas 1.0 through 1.2 remain
readable. If explicit
source and profile files are provided, the verifier checks both hashes. When
`Get-WindowsImage` is available, it confirms the recorded index is inspectable.

The opt-in Windows integration harness is
`tests/integration/Invoke-RecoveryImageBuildIntegration.ps1`. It requires an
existing disposable directory carrying the exact documented marker, keeps the
source WIM outside that directory, performs preflight, and requires
`-ConfirmIntegrationRun`. See `tests/integration/README.md` for usage. It is not
part of ordinary CI and has not been run against a real WIM yet.

The pinned Windows host environment has passed the read-only prerequisite
check against the installed ADK AMD64 `en-US` base WIM. This is environment
qualification only; no staged output or boot qualification is claimed.

## Intended Windows-only pipeline

The operator will install a supported Windows ADK and Windows PE add-on locally.
For this profile, the required installed baseline is ADK and WinPE add-on
`10.1.26100.2454` with Microsoft's current applicable ADK servicing patch.
Do not substitute the `10.1.28000.1` ARM64-only kit for this AMD64 profile.
The guarded executor models these steps, but Windows integration remains to be
completed:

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
WIM remains primary and ISO remains opt-in and currently unimplemented.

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
validation, and cleanup preservation remain mandatory. These mechanics still
require Level 2 Windows/ADK qualification.
