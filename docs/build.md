# Build design

## Current state

`build/Build.ps1` is a non-producing prerequisite skeleton. It validates that
it is running on Windows and locates a user-supplied ADK root; it does not mount,
modify, or emit a WinPE image. Consequently, this repository cannot yet build a
working WIM.

`build/New-RecoveryBuildPlan.ps1` is cross-platform and read-only. Given an
explicit source WIM and image index, it hashes the source and describes staging,
mount, payload, output, and optional ISO actions without performing them. A plan
is not approval to execute and cannot be used to infer a storage target.

```powershell
./build/New-RecoveryBuildPlan.ps1 `
    -SourceWim ./boot.wim `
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
    -SourceWim ./boot.wim `
    -ImageIndex 1 `
    -WhatIf

# Run only after reviewing the plan above on an isolated Windows build host.
./build/Invoke-RecoveryBuild.ps1 `
    -SourceWim ./boot.wim `
    -ImageIndex 1 `
    -ConfirmBuild
```

The executor creates a marked workspace, copies the source WIM, verifies the
copy, mounts only that copy, adds only explicitly supplied optional-component
CABs, copies the project payload, and generates `startnet.cmd` using
`%SystemDrive%` rather than a fixed drive letter. It commits and verifies the
staged WIM, writes the primary WIM plus provenance, and removes only a workspace
whose marker matches the current plan. Failures discard a mounted image before
cleanup; if discard fails, the workspace is preserved for manual recovery.

## Intended Windows-only pipeline

The operator will install a supported Windows ADK and Windows PE add-on locally.
The guarded executor now models these steps, but Windows integration remains to
be completed:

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
