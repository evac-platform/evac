[CmdletBinding()]
param([switch]$NoTui, [switch]$ToolsBar)

$ErrorActionPreference = 'Stop'
$startup = $null
$toolsProcess = $null
$toolsReady = $null
$toolsStop = $null
$tuiStartupBlocked = $null

try {
    $platformRoot = Split-Path -Parent $PSScriptRoot

    $toolsScript = Join-Path $PSScriptRoot 'Start-ScoutToolsBar.ps1'
    $consoleHostScript = Join-Path $PSScriptRoot 'ConsoleHost.ps1'
    if (Test-Path -LiteralPath $consoleHostScript -PathType Leaf) {
        . $consoleHostScript
        if (-not $NoTui) { Set-PrimeConsoleTitle }
    }

    $bootstrapModule = Join-Path `
        $platformRoot `
        'src\Bootstrap\Prime.Bootstrap.psd1'

    if (-not (Test-Path -LiteralPath $bootstrapModule)) {
        throw "EVAC bootstrap module was not found: $bootstrapModule"
    }

    # Resolve only the launch opt-in before bootstrap paints the console. The
    # bootstrap still owns configuration validation and the platform context.
    $launchWinPE = -not $NoTui -and (Test-Path -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT')
    $imageToolsBar = $false
    if ($launchWinPE -and -not $ToolsBar) {
        try {
            $launcherSettings = Import-PowerShellDataFile -LiteralPath (Join-Path $PSScriptRoot 'config.psd1')
            $imageToolsBar = $launcherSettings.Platform.ScoutToolsBar -eq $true
        } catch {
            Write-Verbose "Unable to read the early taskbar opt-in: $($_.Exception.Message)"
        }
    }

    # Prime owns the console first. Paint its splash before starting the dock;
    # the dock later fits the already-visible viewport without taking focus.
    if (Test-Path -LiteralPath $consoleHostScript -PathType Leaf) {
        [void](Set-PrimeConsoleMaximized)
    }

    if (-not $NoTui) {
        $startupScript = Join-Path $PSScriptRoot 'StartupDisplay.ps1'
        if (Test-Path -LiteralPath $startupScript -PathType Leaf) {
            . $startupScript
            if ($null -ne $Host.UI) { $startup = New-PrimeStartupDisplay -RawUI $Host.UI.RawUI }
        }
    }
    $waitForTaskbar = $launchWinPE -and ($ToolsBar -or $imageToolsBar)
    if ($waitForTaskbar) {
        try {
            $consoleHandle = (Get-PrimeConsoleWindowHandle).ToInt64()
            if ($consoleHandle -eq 0) { throw 'Scout taskbar startup requires a native console window.' }
            $handoff = 'Local\EVACScoutTaskbar-' + [Guid]::NewGuid().ToString('N')
            $toolsReady = [Threading.EventWaitHandle]::new($false, [Threading.EventResetMode]::ManualReset, ($handoff + '-ready'))
            $toolsStop = [Threading.EventWaitHandle]::new($false, [Threading.EventResetMode]::ManualReset, ($handoff + '-stop'))
            $toolsArguments = '-NoProfile -STA -File "{0}" -ConsoleHandle {1} -ReadyEventName "{2}-ready" -StopEventName "{2}-stop"' -f $toolsScript,$consoleHandle,$handoff
            $toolsProcess = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') `
                -ArgumentList $toolsArguments -WindowStyle Hidden -PassThru -ErrorAction Stop
            $deadline = [DateTime]::UtcNow.AddSeconds(15)
            while (-not $toolsReady.WaitOne(100)) {
                if ($toolsProcess.HasExited -or [DateTime]::UtcNow -ge $deadline) {
                    throw 'Scout taskbar startup did not complete before the menu.'
                }
            }
            if ($toolsProcess.HasExited) { throw 'Scout taskbar exited before the menu.' }
        } catch {
            if ($null -ne $toolsStop) {
                [void]$toolsStop.Set()
                # A timed-out sidecar must not resize a live menu.
                if ($null -ne $toolsProcess -and -not $toolsProcess.WaitForExit(5000)) {
                    $tuiStartupBlocked = 'Scout taskbar did not stop; TUI startup was withheld to protect the viewport.'
                }
            }
            Write-Warning "Scout Tools is unavailable: $($_.Exception.Message)"
        }
    }
    Import-Module $bootstrapModule -Force -ErrorAction Stop

    $bootstrapArguments = @{ PlatformRoot = $platformRoot; LauncherRoot = $PSScriptRoot }
    if ($null -ne $startup) {
        $renderStartup = Get-Command Show-PrimeStartupStep -CommandType Function
        $bootstrapArguments.StartupProgress = {
            param($Completed, $Label)
            [void](& $renderStartup -Display $startup -Completed $Completed -Label $Label)
        }.GetNewClosure()
    }
    $contexts = @(Start-PrimePlatform @bootstrapArguments)
    if ($contexts.Count -ne 1) {
        throw "Platform initialization returned $($contexts.Count) objects; exactly one PlatformContext is required."
    }
    $global:PlatformContext = $contexts[0]
    if ($null -ne $startup) {
        [void](Show-PrimeStartupStep -Display $startup -Completed 8 -Label 'Preparing the Scout menu')
    }

    $commandModule = Join-Path `
        $platformRoot `
        'src\Commands\Prime.Commands.psd1'
    Import-Module $commandModule -Force -ErrorAction Stop
    $global:CommandCatalog = @(Get-PrimeCommandCatalog)

    if (-not $NoTui) {
        try {
            if ($null -ne $tuiStartupBlocked) { throw $tuiStartupBlocked }
            $tuiModule = Join-Path `
                $platformRoot `
                'src\Tui\Prime.Tui.psd1'
            Import-Module $tuiModule -Force -ErrorAction Stop
            if ($null -ne $startup) {
                [void](Show-PrimeStartupStep -Display $startup -Completed 9 -Label 'Scout is ready')
                Close-PrimeStartupDisplay -Display $startup
            }
            if ($ToolsBar -and -not $launchWinPE) {
                try {
                    $toolsArguments = '-NoProfile -STA -File "{0}" -ConsoleHandle 0' -f $toolsScript
                    $toolsProcess = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') `
                        -ArgumentList $toolsArguments -WindowStyle Hidden -PassThru -ErrorAction Stop
                }
                catch {
                    Write-Warning "Scout Tools is unavailable: $($_.Exception.Message)"
                }
            }
            $tuiResult = Start-PrimeTui -PlatformContext $global:PlatformContext
            if ($null -ne $tuiResult -and
                    [string]$tuiResult.ExitAction -in @('Shutdown','Reboot')) {
                Write-Host ('WinPE completion action: '+$tuiResult.ExitAction)
                Stop-PrimePlatform -Context $global:PlatformContext -Action $tuiResult.ExitAction | Out-Null
                return
            }
        }
        catch {
            if ($null -ne $startup) { Close-PrimeStartupDisplay -Display $startup }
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
    if ($null -ne $startup) { Close-PrimeStartupDisplay -Display $startup }
    Write-Host ''
    Write-Host 'EVAC Prime failed to start.' -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    Write-Host ''

    # Keep the shell available in WinPE so startup failures
    # do not leave the technician with an unusable environment.
    exit 1
}
finally {
    if ($null -ne $toolsStop) { [void]$toolsStop.Set() }
    if ($null -ne $toolsProcess) {
        try { if (-not $toolsProcess.HasExited) { [void]$toolsProcess.CloseMainWindow() } }
        catch { Write-Verbose "Unable to close Scout Tools: $($_.Exception.Message)" }
        finally { $toolsProcess.Dispose() }
    }
    if ($null -ne $toolsReady) { $toolsReady.Dispose() }
    if ($null -ne $toolsStop) { $toolsStop.Dispose() }
}
