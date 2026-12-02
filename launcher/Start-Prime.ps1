[CmdletBinding()]
param([switch]$NoTui)

$ErrorActionPreference = 'Stop'

try {
    $platformRoot = Split-Path -Parent $PSScriptRoot

    $consoleHostScript = Join-Path $PSScriptRoot 'ConsoleHost.ps1'
    if (Test-Path -LiteralPath $consoleHostScript -PathType Leaf) {
        . $consoleHostScript
        [void](Set-PrimeConsoleMaximized)
    }

    $bootstrapModule = Join-Path `
        $platformRoot `
        'src\Bootstrap\Prime.Bootstrap.psd1'

    if (-not (Test-Path -LiteralPath $bootstrapModule)) {
        throw "EVAC bootstrap module was not found: $bootstrapModule"
    }

    Import-Module $bootstrapModule -Force -ErrorAction Stop

    $contexts = @(Start-PrimePlatform `
            -PlatformRoot $platformRoot `
            -LauncherRoot $PSScriptRoot)
    if ($contexts.Count -ne 1) {
        throw "Platform initialization returned $($contexts.Count) objects; exactly one PlatformContext is required."
    }
    $global:PlatformContext = $contexts[0]

    $commandModule = Join-Path `
        $platformRoot `
        'src\Commands\Prime.Commands.psd1'
    Import-Module $commandModule -Force -ErrorAction Stop
    $global:CommandCatalog = @(Get-PrimeCommandCatalog)

    if (-not $NoTui) {
        try {
            $tuiModule = Join-Path `
                $platformRoot `
                'src\Tui\Prime.Tui.psd1'
            Import-Module $tuiModule -Force -ErrorAction Stop
            $tuiResult = Start-PrimeTui -PlatformContext $global:PlatformContext
            if ($null -ne $tuiResult -and
                    [string]$tuiResult.ExitAction -in @('Shutdown','Reboot')) {
                Write-Host ('WinPE completion action: '+$tuiResult.ExitAction)
                Stop-PrimePlatform -Context $global:PlatformContext -Action $tuiResult.ExitAction | Out-Null
                return
            }
        }
        catch {
            Write-Warning "The console TUI could not start: $($_.Exception.Message)"
            Write-Host 'Continuing with the basic PowerShell command fallback.'
        }
    }

    Write-Host "Platform context retained for session $($global:PlatformContext.SessionId)."
    $mutatingCommandCount = @($global:CommandCatalog | Where-Object {
            $_.IsMutating
        }).Count
    Write-Host "$($global:CommandCatalog.Count) commands are available; $mutatingCommandCount can change runtime or persistent state."
    Write-Host 'Destructive and persistent operations require exact confirmation; bounded runtime recovery uses its declared approval policy.'
    Write-Host 'Use $PlatformContext, Get-PrimeCommandCatalog, and Invoke-PrimeCommand from this PowerShell process.'
    Write-Host 'Run the repo-owned read-only discovery command:'
    Write-Host "& (Join-Path `$PlatformContext.PlatformRoot 'src\Qualification\Invoke-PrimeDiscoveryQualification.ps1') -PlatformContext `$PlatformContext"
}
catch {
    Write-Host ''
    Write-Host 'EVAC Prime failed to start.' -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    Write-Host ''

    # Keep the shell available in WinPE so startup failures
    # do not leave the technician with an unusable environment.
    exit 1
}
