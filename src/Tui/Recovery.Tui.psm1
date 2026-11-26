#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$commandsModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Commands/Recovery.Commands.psd1'
Import-Module $commandsModule -ErrorAction Stop
$networkingModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Networking/Recovery.Networking.psd1'
Import-Module $networkingModule -ErrorAction Stop
Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Restore/Recovery.RestoreInspection.psd1') -ErrorAction Stop

foreach ($privateFile in @(
        'ViewModels.ps1'
        'CommandDispatch.ps1'
        'RestoreMenu.ps1'
        'RestoreOverwrite.ps1'
        'Navigation.ps1'
        'Rendering.ps1'
        'Foundation.ps1'
        'Host.ps1'
        'TimeMenu.ps1'
        'VhdxCaptureMenu.ps1'
        'MacriumRestoreMenu.ps1'
        'DiskWipeMenu.ps1'
    )) {
    . (Join-Path $PSScriptRoot $privateFile)
}

Export-ModuleMember -Function @(
    'Format-RecoveryTuiScreen'
    'Get-RecoveryTuiViewModel'
    'Invoke-RecoveryTuiAction'
    'Move-RecoveryTuiSelection'
    'New-RecoveryTuiState'
    'Set-RecoveryTuiPage'
    'Start-RecoveryTui'
    'Test-RecoveryTuiFoundation'
)
