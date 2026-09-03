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

    # This script-scoped handoff is the retained root for the future command
    # host/TUI. No native tools or destructive operations are invoked here.
    Write-Host "Platform context retained for session $($script:PlatformContext.SessionId)."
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
