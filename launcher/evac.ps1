#Requires -Version 5.1
<#
.SYNOPSIS
EVAC command-line dispatcher. Exactly two commands are provided.

.DESCRIPTION
  evac scan      Fresh read-only storage discovery; add -IncludeWindows to also
                 list existing offline Windows installations.
  evac rollout   Restore a WIM image, deploy a generalized image or restore a
                 Macrium Reflect 8 .mrimg backup, or restore a VHDX capture to disk. This runs the same Prime TUI
                 workflows as the console menus: image-type restrictions,
                 explicit target selection, one review and confirmation.
#>
[CmdletBinding()]
param (
    [Parameter(Position = 0)]
    [string]$Command,

    [switch]$IncludeWindows,

    [ValidateSet('Wim', 'Deployment', 'Mrimg', 'Vhdx')]
    [string]$Mode
)

$ErrorActionPreference = 'Stop'

function Write-EvacUsage {
    Write-Host 'Usage: evac <command>'
    Write-Host ''
    Write-Host '  scan      Fresh storage discovery (add -IncludeWindows to list Windows installations)'
    Write-Host '  rollout   Restore a WIM image, deploy a generalized image or restore an .mrimg backup'
}

if ($Command -notin @('scan', 'rollout')) {
    if (-not [string]::IsNullOrWhiteSpace($Command)) {
        Write-Host ('Unknown command: {0}' -f $Command) -ForegroundColor Red
        Write-Host ''
    }
    Write-EvacUsage
    if ([string]::IsNullOrWhiteSpace($Command)) { return }
    exit 2
}

try {
    $platformRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $platformRoot 'src\Bootstrap\Prime.Bootstrap.psd1') -Force -ErrorAction Stop
    $contexts = @(Start-PrimePlatform -PlatformRoot $platformRoot -LauncherRoot $PSScriptRoot)
    if ($contexts.Count -ne 1) {
        throw "Platform initialization returned $($contexts.Count) objects; exactly one PlatformContext is required."
    }
    $context = $contexts[0]
    Import-Module (Join-Path $platformRoot 'src\Commands\Prime.Commands.psd1') -Force -ErrorAction Stop
    Import-Module (Join-Path $platformRoot 'src\Tui\Prime.Tui.psd1') -Force -ErrorAction Stop

    switch ($Command) {
        'scan' {
            [void](Invoke-PrimeTuiScan -PlatformContext $context -IncludeWindowsInstallations:$IncludeWindows)
        }
        'rollout' {
            $arguments = @{ PlatformContext = $context }
            if (-not [string]::IsNullOrWhiteSpace($Mode)) { $arguments.Mode = $Mode }
            $rollout=Invoke-PrimeTuiRollout @arguments
            if($rollout.ExitAction -in @('Reboot','Shutdown')) {
                Stop-PrimePlatform -Context $context -Action $rollout.ExitAction | Out-Null
            }
        }
    }
}
catch [System.OperationCanceledException] {
    Write-Host $_.Exception.Message
}
catch {
    Write-Host ''
    Write-Host ('evac {0} failed: {1}' -f $Command, $_.Exception.Message) -ForegroundColor Red
    exit 1
}
