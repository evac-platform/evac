# Integration tests

Windows-only tests requiring ADK, WinPE, DISM, or storage fixtures belong here.
They must use disposable, isolated resources and remain disabled unless the
environment carries an explicit marker.

## Staged WIM build integration

`Invoke-RecoveryImageBuildIntegration.ps1` accepts any operator-supplied WIM;
it does not default to, discover, or preferentially select a repository
`boot.wim`. The source must be outside the disposable integration root and is
hashed before and after the build.

Prepare a dedicated empty directory on an elevated Windows test host, then add
the exact opt-in marker:

```powershell
$integrationRoot = Read-Host 'Path to a dedicated disposable integration directory'
New-Item -Path $integrationRoot -ItemType Directory
Set-Content `
    -LiteralPath (Join-Path $integrationRoot '.winpe-recovery-integration') `
    -Value 'WINPE_RECOVERY_DISPOSABLE_BUILD_ROOT' `
    -NoNewline
```

Run preflight and review its checks before integration:

```powershell
$sourceWim = Read-Host 'Path to your source WIM'
$ocRoot = Read-Host 'Path to the matching amd64 WinPE_OCs directory'
./build/Test-RecoveryBuildPrerequisite.ps1 `
    -SourceWim $sourceWim `
    -ImageIndex 1 `
    -OptionalComponentRoot $ocRoot

./tests/integration/Invoke-RecoveryImageBuildIntegration.ps1 `
    -SourceWim $sourceWim `
    -ImageIndex 1 `
    -IntegrationRoot $integrationRoot `
    -OptionalComponentRoot $ocRoot `
    -WhatIf
```

Actual execution additionally requires `-ConfirmIntegrationRun`. Existing
generated output additionally requires `-AllowOutputReplacement`. The harness
uses only the marked directory for work and output; it performs no disk or boot
mutation. Keep this test disabled in ordinary unit-test and CI runs.

This is Level 2 Windows/ADK validation, not boot qualification. After building,
boot that exact candidate in a disposable VM and follow
[`../qualification/README.md`](../qualification/README.md) to capture the
PowerShell runtime self-test evidence.
