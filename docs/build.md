# Build design

## Current state

`build/Test-RecoveryBuildPrerequisite.ps1` is the canonical read-only preflight.
It accepts an explicit operator-supplied WIM, verifies its hash and selected
image index, and checks Windows, elevation, native DISM commands, and optional
component CABs. `build/Build.ps1` remains a validation-only compatibility entry.

```powershell
$sourceWim = Read-Host 'Path to your source WIM'
$ocRoot = Read-Host 'Path to the matching amd64 WinPE_OCs directory'
./build/Test-RecoveryBuildPrerequisite.ps1 `
    -SourceWim $sourceWim `
    -ImageIndex 1 `
    -OptionalComponentRoot $ocRoot
```

There is intentionally no default `boot.wim`. A user may keep the input inside
or outside the repository, but must select it explicitly. Planning, preflight,
and execution treat it as immutable.

`build/New-RecoveryBuildPlan.ps1` is cross-platform and read-only. Given an
explicit source WIM and image index, it hashes the source and describes staging,
mount, payload, output, and optional ISO actions without performing them. A plan
is not approval to execute and cannot be used to infer a storage target.

```powershell
./build/New-RecoveryBuildPlan.ps1 `
    -SourceWim $sourceWim `
    -ImageIndex 1 `
    -OptionalComponentRoot $ocRoot
```

The default repository profile is
`build/profiles/WinPE-Recovery.amd64.psd1`. It targets patched ADK
`10.1.26100.2454`, AMD64 Windows PE build `10.0.26100`, and `en-US`. The ordered
package set is WMI, NetFX, Scripting, PowerShell, StorageWMI, and DismCmdlets,
with each neutral CAB immediately followed by its matching language CAB. The
profile and every resolved CAB are hashed. See
[ADR 0001](decisions/0001-supported-winpe-build-profile.md).

Read-only planning and source-only preflight may omit
`-OptionalComponentRoot`. Actual execution requires it. Additional
`-OptionalComponentPath` values are explicit supplemental packages installed
after the required profile packages.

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
    -OptionalComponentRoot $ocRoot `
    -WhatIf

# Run only after reviewing the plan above on an isolated Windows build host.
./build/Invoke-RecoveryBuild.ps1 `
    -SourceWim $sourceWim `
    -ImageIndex 1 `
    -OptionalComponentRoot $ocRoot `
    -ConfirmBuild
```

The executor creates a marked workspace, copies the source WIM, verifies the
copy, and mounts only that copy. Before installing the first profile package,
it checks every DISM package identity, architecture, language, and version
against the selected WIM and profile. It then adds the explicitly supplied
components, copies the project payload, and generates `startnet.cmd` using
`%SystemDrive%` rather than a fixed drive letter. Before committing, it verifies
that the launcher, every planned module directory, and the exact generated
startup content exist in the mounted image. It then commits and verifies the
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
schema 1.2 and record the platform version, full Git commit when available,
runtime payload path/size/SHA-256 records, profile ID, ADK target, architecture,
language, and profile SHA-256. Schemas 1.0 and 1.1 remain readable. If explicit
source and profile files are provided, the verifier checks both hashes. When
`Get-WindowsImage` is available, it confirms the recorded index is inspectable.

The opt-in Windows integration harness is
`tests/integration/Invoke-RecoveryImageBuildIntegration.ps1`. It requires an
existing disposable directory carrying the exact documented marker, keeps the
source WIM outside that directory, performs preflight, and requires
`-ConfirmIntegrationRun`. See `tests/integration/README.md` for usage. It is not
part of ordinary CI and has not been run against a real WIM yet.

## Intended Windows-only pipeline

The operator will install a supported Windows ADK and Windows PE add-on locally.
The guarded executor models these steps, but Windows integration remains to be
completed:

1. validate Windows, elevation, the selected WIM, profile, local ADK packages,
   and free space;
2. copy an ADK-provided base image into an isolated working directory;
3. mount the copy and add explicitly configured optional components;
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
Git, timestamp, profile, architecture, and ADK identity.

Preflight detects a registered image at the planned mount path but never cleans
it automatically. It stops with exact-path discard guidance for technician
review. The plan marker, staged-copy rule, source/output hashes, package
validation, and cleanup preservation remain mandatory. These mechanics still
require Level 2 Windows/ADK qualification.
