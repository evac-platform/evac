[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

try {
    $platformRoot = Split-Path -Parent $PSScriptRoot

    $bootstrapModule = Join-Path `
        $platformRoot `
        'src\Bootstrap\Recovery.Bootstrap.psd1'

    if (-not (Test-Path -LiteralPath $bootstrapModule)) {
        throw "Recovery bootstrap module was not found: $bootstrapModule"
    }

    Import-Module $bootstrapModule -Force -ErrorAction Stop

    $script:PlatformContext = Start-RecoveryPlatform `
        -PlatformRoot $platformRoot `
        -LauncherRoot $PSScriptRoot

    $commandModule = Join-Path `
        $platformRoot `
        'src\Commands\Recovery.Commands.psd1'
    Import-Module $commandModule -Force -ErrorAction Stop
    $script:CommandCatalog = @(Get-RecoveryCommandCatalog)

    # This script-scoped handoff is the retained root for the future command
    # host/TUI. No native tools or destructive operations are invoked here.
    Write-Host "Platform context retained for session $($script:PlatformContext.SessionId)."
    $mutatingCommandCount = @($script:CommandCatalog | Where-Object {
            $_.IsMutating
        }).Count
    Write-Host "$($script:CommandCatalog.Count) commands are available; $mutatingCommandCount require exact confirmation."
}
catch {
    Write-Host ''
    Write-Host 'WinPE Recovery Platform failed to start.' -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    Write-Host ''

    # Keep the shell available in WinPE so startup failures
    # do not leave the technician with an unusable environment.
    exit 1
}
