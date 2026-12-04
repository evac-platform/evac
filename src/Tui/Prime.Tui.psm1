#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$commandsModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Commands/Prime.Commands.psd1'
Import-Module $commandsModule -ErrorAction Stop
$networkingModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Networking/Prime.Networking.psd1'
Import-Module $networkingModule -ErrorAction Stop
Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Restore/Prime.RestoreInspection.psd1') -ErrorAction Stop

foreach ($privateFile in @(
        'ViewModels.ps1'
        'CommandDispatch.ps1'
        'RestoreCompletion.ps1'
        'RestoreMenu.ps1'
        'RestoreOverwrite.ps1'
        'Navigation.ps1'
        'Rendering.ps1'
        'Foundation.ps1'
        'DriveScan.ps1'
        'Host.ps1'
        'TimeMenu.ps1'
        'VhdxCaptureMenu.ps1'
        'VhdxRestoreMenu.ps1'
        'MacriumRestoreMenu.ps1'
        'DiskWipeMenu.ps1'
        'EvacCommands.ps1'
    )) {
    . (Join-Path $PSScriptRoot $privateFile)
}

Export-ModuleMember -Function @(
    'Format-PrimeTuiScreen'
    'Get-PrimeTuiViewModel'
    'Invoke-PrimeTuiAction'
    'Invoke-PrimeTuiRollout'
    'Invoke-PrimeTuiScan'
    'Move-PrimeTuiSelection'
    'New-PrimeTuiState'
    'Set-PrimeTuiPage'
    'Start-PrimeTui'
    'Test-PrimeTuiFoundation'
)
