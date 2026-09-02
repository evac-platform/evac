[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

try {
    $platformRoot = Split-Path -Parent $PSScriptRoot

    $bootstrapModule = Join-Path `
        $platformRoot `
        'modules\Bootstrap\Recovery.Bootstrap.psm1'

    if (-not (Test-Path -LiteralPath $bootstrapModule)) {
        throw "Recovery bootstrap module was not found: $bootstrapModule"
    }

    Import-Module $bootstrapModule -Force -ErrorAction Stop

    $platformContext = Start-RecoveryPlatform `
        -PlatformRoot $platformRoot `
        -LauncherRoot $PSScriptRoot

    # The context will be handed to the technician launcher after its
    # architecture is selected. Assignment prevents diagnostic objects from
    # being formatted as incidental console output during bootstrap.
    $null = $platformContext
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
