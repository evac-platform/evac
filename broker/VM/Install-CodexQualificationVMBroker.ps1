#requires -Version 5.1
#requires -RunAsAdministrator

<#
.SYNOPSIS
Installs or updates the Codex WinPE qualification-VM broker from this repository.

.DESCRIPTION
Deploys the broker server script and its client to
C:\ProgramData\CodexQualificationVM, sets least-privilege ACLs so that only
SYSTEM and Administrators can see queued or in-flight requests, grants one
technician account permission to queue requests and read results, and
registers the on-demand "Codex WinPE Qualification VM Broker" scheduled task
that runs the broker as SYSTEM.

This broker is independent of the DISM/WinPE elevation broker installed by
Install-CodexWinPEElevationBroker.ps1 (see ../README.md): different
ProgramData root, different scheduled task, different queue. It is dedicated
to Hyper-V lifecycle and log-export operations against one fixed virtual
machine, 'WinPE-Qualification'.

Re-running this script is safe: it updates the deployed scripts and the
scheduled task definition in place and leaves any queued or completed
requests, log disks, or exported logs untouched.

.PARAMETER TechnicianAccount
The account that may queue broker requests and read their results, in
DOMAIN\User or COMPUTER\User form. Defaults to the current interactive user.

.PARAMETER Uninstall
Removes the scheduled task and the entire broker directory instead of
installing it. Never touches the Hyper-V virtual machine itself.
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param (
    [ValidateNotNullOrEmpty()]
    [string]$TechnicianAccount = ('{0}\{1}' -f $env:USERDOMAIN, $env:USERNAME),

    [switch]$Uninstall
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$TaskName = 'Codex WinPE Qualification VM Broker'
$BrokerRoot = 'C:\ProgramData\CodexQualificationVM'
$QueueRoot = Join-Path $BrokerRoot 'Queue'
$ProcessingRoot = Join-Path $BrokerRoot 'Processing'
$ResultRoot = Join-Path $BrokerRoot 'Results'
$LogRoot = Join-Path $BrokerRoot 'Logs'
$LogDiskRoot = Join-Path $BrokerRoot 'LogDisks'
$ExportedLogRoot = Join-Path $BrokerRoot 'ExportedLogs'
$ClientRoot = Join-Path $BrokerRoot 'Client'
$ServerScriptDestination = Join-Path $BrokerRoot 'Invoke-CodexQualificationVMBroker.ps1'
$ClientScriptDestination = Join-Path $ClientRoot 'Invoke-ElevatedQualificationVM.ps1'

$repositoryBrokerVMRoot = $PSScriptRoot
$serverScriptSource = Join-Path $repositoryBrokerVMRoot 'Invoke-CodexQualificationVMBroker.ps1'
$clientScriptSource = Join-Path $repositoryBrokerVMRoot 'Client\Invoke-ElevatedQualificationVM.ps1'

if ($Uninstall) {
    if (-not $PSCmdlet.ShouldProcess($BrokerRoot, "Remove the '$TaskName' scheduled task and broker directory")) {
        return
    }
    if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
        Write-Host "[OK] Removed scheduled task: $TaskName"
    }
    if (Test-Path -LiteralPath $BrokerRoot) {
        Remove-Item -LiteralPath $BrokerRoot -Recurse -Force
        Write-Host "[OK] Removed broker directory: $BrokerRoot"
    }
    Write-Host '[OK] The Hyper-V virtual machine and its virtual disks were not touched.'
    return
}

if (-not (Get-Module -ListAvailable -Name Hyper-V)) {
    throw 'The Hyper-V PowerShell module is not available on this host. Install the Hyper-V feature before installing this broker.'
}

if (-not (Test-Path -LiteralPath $serverScriptSource -PathType Leaf)) {
    throw "Broker server script was not found next to this installer: $serverScriptSource"
}
if (-not (Test-Path -LiteralPath $clientScriptSource -PathType Leaf)) {
    throw "Broker client script was not found next to this installer: $clientScriptSource"
}

try {
    $technicianSid = (New-Object Security.Principal.NTAccount($TechnicianAccount)).
        Translate([Security.Principal.SecurityIdentifier])
}
catch {
    throw "TechnicianAccount '$TechnicianAccount' could not be resolved to a security identifier: $($_.Exception.Message)"
}
$systemSid = New-Object Security.Principal.SecurityIdentifier('S-1-5-18')
$administratorsSid = New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')

function Set-QualificationVMBrokerDirectoryAcl {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param (
        [Parameter(Mandatory)]
        [string]$LiteralPath,

        [Security.AccessControl.FileSystemRights]$TechnicianRights
    )

    if (-not $PSCmdlet.ShouldProcess($LiteralPath, 'Set least-privilege ACL')) {
        return
    }

    $acl = New-Object Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)
    $acl.SetOwner($administratorsSid)

    $inheritance = [Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
    $propagation = [Security.AccessControl.PropagationFlags]::None

    foreach ($sid in @($systemSid, $administratorsSid)) {
        $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule(
                    $sid,
                    [Security.AccessControl.FileSystemRights]::FullControl,
                    $inheritance,
                    $propagation,
                    [Security.AccessControl.AccessControlType]::Allow
                )))
    }
    if ($TechnicianRights) {
        $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule(
                    $technicianSid,
                    $TechnicianRights,
                    $inheritance,
                    $propagation,
                    [Security.AccessControl.AccessControlType]::Allow
                )))
    }

    Set-Acl -LiteralPath $LiteralPath -AclObject $acl
}

Write-Host "Installing the Codex WinPE qualification VM broker for $TechnicianAccount" -ForegroundColor Cyan

foreach ($directory in @($BrokerRoot, $QueueRoot, $ProcessingRoot, $ResultRoot, $LogRoot, $LogDiskRoot, $ExportedLogRoot, $ClientRoot)) {
    if (-not (Test-Path -LiteralPath $directory -PathType Container)) {
        if ($PSCmdlet.ShouldProcess($directory, 'Create directory')) {
            [void] (New-Item -ItemType Directory -Path $directory -Force)
        }
    }
}

# The root, Results, Logs, ExportedLogs, and Client are read-only for the
# technician: they can see what is running and read completed results, log
# exports, and screenshots, but cannot tamper with broker source, logs, or
# another request's outcome before it is claimed.
Set-QualificationVMBrokerDirectoryAcl -LiteralPath $BrokerRoot `
    -TechnicianRights ([Security.AccessControl.FileSystemRights]'ReadAndExecute, Synchronize')
Set-QualificationVMBrokerDirectoryAcl -LiteralPath $ResultRoot `
    -TechnicianRights ([Security.AccessControl.FileSystemRights]'ReadAndExecute, Synchronize')
Set-QualificationVMBrokerDirectoryAcl -LiteralPath $LogRoot `
    -TechnicianRights ([Security.AccessControl.FileSystemRights]'ReadAndExecute, Synchronize')
Set-QualificationVMBrokerDirectoryAcl -LiteralPath $ExportedLogRoot `
    -TechnicianRights ([Security.AccessControl.FileSystemRights]'ReadAndExecute, Synchronize')
Set-QualificationVMBrokerDirectoryAcl -LiteralPath $ClientRoot `
    -TechnicianRights ([Security.AccessControl.FileSystemRights]'ReadAndExecute, Synchronize')

# LogDisks holds broker-managed *.vhdx files. The broker itself creates,
# attaches, mounts, and deletes them (New-VHD/Add-VMHardDiskDrive/Mount-VHD/
# Remove-LogDiskFile); the technician never writes here directly.
Set-QualificationVMBrokerDirectoryAcl -LiteralPath $LogDiskRoot `
    -TechnicianRights ([Security.AccessControl.FileSystemRights]'ReadAndExecute, Synchronize')

# Queue is the one place the technician may write: dropping a new request.
Set-QualificationVMBrokerDirectoryAcl -LiteralPath $QueueRoot `
    -TechnicianRights ([Security.AccessControl.FileSystemRights]'Modify, Synchronize')

# Processing holds claimed, not-yet-completed requests. SYSTEM and
# Administrators only; the technician cannot see or race an in-flight request.
Set-QualificationVMBrokerDirectoryAcl -LiteralPath $ProcessingRoot

if ($PSCmdlet.ShouldProcess($ServerScriptDestination, 'Deploy broker server script')) {
    Copy-Item -LiteralPath $serverScriptSource -Destination $ServerScriptDestination -Force
}
if ($PSCmdlet.ShouldProcess($ClientScriptDestination, 'Deploy broker client script')) {
    Copy-Item -LiteralPath $clientScriptSource -Destination $ClientScriptDestination -Force
}

$action = New-ScheduledTaskAction `
    -Execute (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') `
    -Argument ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}"' -f $ServerScriptDestination) `
    -WorkingDirectory $BrokerRoot
$principal = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet `
    -MultipleInstances Queue `
    -ExecutionTimeLimit (New-TimeSpan -Hours 2) `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -StartWhenAvailable

if ($PSCmdlet.ShouldProcess($TaskName, 'Register scheduled task')) {
    Register-ScheduledTask `
        -TaskName $TaskName `
        -Action $action `
        -Principal $principal `
        -Settings $settings `
        -Description "Restricted SYSTEM broker for allowlisted Hyper-V operations against the fixed 'WinPE-Qualification' VM, submitted through a protected queue." `
        -Force | Out-Null

    # Register-ScheduledTask defaults this SYSTEM-owned task to administrators.
    # The technician also needs read + execute on the task object itself so the
    # unelevated client can call Start-ScheduledTask after publishing a request.
    $scheduler = New-Object -ComObject 'Schedule.Service'
    $scheduler.Connect()
    $registeredTask = $scheduler.GetFolder('\').GetTask("\$TaskName")
    $taskSddl = 'O:BAG:SYD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;GRGX;;;{0})' -f `
        $technicianSid.Value
    $registeredTask.SetSecurityDescriptor($taskSddl, 0)
}

Write-Host "[OK] Broker installed at $BrokerRoot" -ForegroundColor Green
Write-Host "[OK] Scheduled task '$TaskName' is registered to run as SYSTEM on demand." -ForegroundColor Green
Write-Host "[OK] $TechnicianAccount can queue requests and read results without further elevation." -ForegroundColor Green
Write-Host ''
Write-Host 'Verify with (no elevation required):' -ForegroundColor Cyan
Write-Host "  & '$ClientScriptDestination' -Operation Get-VM"
