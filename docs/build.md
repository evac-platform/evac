# Build design

## Current state

`build/Test-RecoveryBuildPrerequisite.ps1` is the canonical read-only preflight.
It accepts an explicit operator-supplied WIM, verifies its hash and selected
image index, and checks Windows, elevation, native DISM commands, and optional
component CABs. `build/Build.ps1` remains a validation-only compatibility entry.

```powershell
$sourceWim = Read-Host 'Path to your source WIM'
./build/Test-RecoveryBuildPrerequisite.ps1 `
    -SourceWim $sourceWim `
    -ImageIndex 1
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
    -ImageIndex 1
```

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

The executor creates a marked workspace, copies the source WIM, verifies the
copy, mounts only that copy, adds only explicitly supplied optional-component
CABs, copies the project payload, and generates `startnet.cmd` using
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
    -SourceWim $sourceWim
```

The verifier checks the provenance schema and output SHA-256. If the explicit
source is provided, it also checks the source SHA-256. When `Get-WindowsImage`
is available, it confirms the recorded index is inspectable in the output.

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

1. validate Windows, elevation, architecture, ADK/WinPE paths, and free space;
2. copy an ADK-provided base image into an isolated working directory;
3. mount the copy and add explicitly configured optional components;
4. copy project bootstrap, launcher, modules, and approved plugin payloads;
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
