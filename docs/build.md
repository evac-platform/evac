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

## Intended Windows-only pipeline

The operator will install a supported Windows ADK and Windows PE add-on locally.
The eventual build will:

1. validate Windows, elevation, architecture, ADK/WinPE paths, and free space;
2. copy an ADK-provided base image into an isolated working directory;
3. mount the copy and add explicitly configured optional components;
4. copy project bootstrap, launcher, modules, and approved plugin payloads;
5. configure startup, validate content, and safely unmount;
6. write `dist/WinPE-Recovery.wim` as the primary artifact; and
7. optionally write `dist/WinPE-Recovery.iso` only when explicitly requested.

The pipeline must never modify source media in place or automatically download
ADK, WinPE, drivers, Windows images, or third-party binaries. Intermediate and
output directories are ignored by Git.

## Development versus image assembly

Documentation checks, repository-policy checks, and PowerShell parsing can run
on Linux CI using PowerShell Core for syntax validation. Pester compatibility
tests can run without ADK where behavior is mocked. Image assembly, DISM
integration, Windows PowerShell 5.1 validation, and boot tests require Windows.
