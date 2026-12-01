#requires -Version 5.1
#requires -RunAsAdministrator

<#
.SYNOPSIS
Installs or updates the EVAC host qualification broker from this repository.

.DESCRIPTION
Deploys the broker server, the fixed reader-test payload (plus the exact C#
sources it compiles) and a SHA-256 payload manifest to
C:\ProgramData\EvacHostQualification, locks the folders to SYSTEM and
Administrators (the technician may only drop requests and read results), and
registers the on-demand "EVAC Host Qualification Broker" scheduled task as
SYSTEM.

Independent of the DISM broker and the qualification-VM broker. It runs one
fixed disposable-fixture test of the read-only VHDX reader. It cannot run
restores, scripts, or open any disk other than that fixture. Re-running is
safe and leaves queued requests and results untouched.

.PARAMETER TechnicianAccount
Account allowed to queue requests and read results (DOMAIN\User). Defaults to
the current interactive user.

.PARAMETER Uninstall
Removes the scheduled task and the broker directory.
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param (
    [ValidateNotNullOrEmpty()][string]$TechnicianAccount = ('{0}\{1}' -f $env:USERDOMAIN, $env:USERNAME),
    [switch]$Uninstall
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$TaskName = 'EVAC Host Qualification Broker'
$BrokerRoot = 'C:\ProgramData\EvacHostQualification'
$directories = [ordered]@{
    Queue = Join-Path $BrokerRoot 'Queue'; Processing = Join-Path $BrokerRoot 'Processing'
    Results = Join-Path $BrokerRoot 'Results'; Logs = Join-Path $BrokerRoot 'Logs'
    Work = Join-Path $BrokerRoot 'Work'; Payload = Join-Path $BrokerRoot 'Payload'; Client = Join-Path $BrokerRoot 'Client'
}
$serverDestination = Join-Path $BrokerRoot 'Invoke-EvacHostQualificationBroker.ps1'

$hostRoot = $PSScriptRoot
$repositoryRoot = Split-Path (Split-Path $hostRoot -Parent) -Parent
$serverSource = Join-Path $hostRoot 'Invoke-EvacHostQualificationBroker.ps1'
$clientSource = Join-Path $hostRoot 'Client\Invoke-ElevatedHostQualification.ps1'
$payloadSources = @(
    (Join-Path $hostRoot 'Invoke-VhdxReaderQualification.ps1')
    (Join-Path $repositoryRoot 'src\Restore\VhdxRestoreNative.cs')
    (Join-Path $repositoryRoot 'src\Capture\VhdxNative.cs')
    (Join-Path $repositoryRoot 'src\Capture\VhdxNtfsAllocation.cs')
    (Join-Path $repositoryRoot 'src\Capture\VhdxSparseWriter.cs')
)

if ($Uninstall) {
    if (-not $PSCmdlet.ShouldProcess($BrokerRoot, "Remove the '$TaskName' scheduled task and broker directory")) { return }
    if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) { Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false; Write-Host "[OK] Removed scheduled task: $TaskName" }
    if (Test-Path -LiteralPath $BrokerRoot) { Remove-Item -LiteralPath $BrokerRoot -Recurse -Force; Write-Host "[OK] Removed broker directory: $BrokerRoot" }
    return
}

foreach ($source in @($serverSource, $clientSource) + $payloadSources) {
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "Required source file was not found: $source" }
}
try { $technicianSid = (New-Object Security.Principal.NTAccount($TechnicianAccount)).Translate([Security.Principal.SecurityIdentifier]) }
catch { throw "TechnicianAccount '$TechnicianAccount' could not be resolved: $($_.Exception.Message)" }
$systemSid = New-Object Security.Principal.SecurityIdentifier('S-1-5-18')
$administratorsSid = New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')

function Set-HostBrokerDirectoryAcl {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param ([Parameter(Mandatory)][string]$LiteralPath, [Security.AccessControl.FileSystemRights]$TechnicianRights)
    if (-not $PSCmdlet.ShouldProcess($LiteralPath, 'Set least-privilege ACL')) { return }
    $acl = New-Object Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)
    $acl.SetOwner($administratorsSid)
    $inherit = [Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
    $none = [Security.AccessControl.PropagationFlags]::None
    foreach ($sid in @($systemSid, $administratorsSid)) {
        $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($sid, [Security.AccessControl.FileSystemRights]::FullControl, $inherit, $none, [Security.AccessControl.AccessControlType]::Allow)))
    }
    if ($TechnicianRights) {
        $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($technicianSid, $TechnicianRights, $inherit, $none, [Security.AccessControl.AccessControlType]::Allow)))
    }
    Set-Acl -LiteralPath $LiteralPath -AclObject $acl
}

Write-Host "Installing the EVAC host qualification broker for $TechnicianAccount" -ForegroundColor Cyan
foreach ($directory in @($BrokerRoot) + @($directories.Values)) {
    if (-not (Test-Path -LiteralPath $directory -PathType Container) -and $PSCmdlet.ShouldProcess($directory, 'Create directory')) { [void](New-Item -ItemType Directory -Path $directory -Force) }
}

$readOnly = [Security.AccessControl.FileSystemRights]'ReadAndExecute, Synchronize'
foreach ($path in @($BrokerRoot, $directories.Results, $directories.Logs, $directories.Client)) { Set-HostBrokerDirectoryAcl -LiteralPath $path -TechnicianRights $readOnly }
# Queue is the only place the technician writes: dropping a request.
Set-HostBrokerDirectoryAcl -LiteralPath $directories.Queue -TechnicianRights ([Security.AccessControl.FileSystemRights]'Modify, Synchronize')
# Processing, Work and Payload are invisible to the technician: no in-flight
# races, no fixture access, and no way to alter what SYSTEM executes.
foreach ($path in @($directories.Processing, $directories.Work, $directories.Payload)) { Set-HostBrokerDirectoryAcl -LiteralPath $path }

if ($PSCmdlet.ShouldProcess($directories.Payload, 'Deploy payload and SHA-256 manifest')) {
    Get-ChildItem -LiteralPath $directories.Payload -Force | Remove-Item -Recurse -Force
    $files = foreach ($source in $payloadSources) {
        Copy-Item -LiteralPath $source -Destination $directories.Payload -Force
        $copied = Join-Path $directories.Payload (Split-Path $source -Leaf)
        [pscustomobject]@{ Name = (Split-Path $source -Leaf); Sha256 = (Get-FileHash -LiteralPath $copied -Algorithm SHA256).Hash.ToLowerInvariant() }
    }
    [IO.File]::WriteAllText((Join-Path $directories.Payload 'payload.manifest.json'), (([ordered]@{ SchemaVersion = 1; Files = @($files) }) | ConvertTo-Json -Depth 4), (New-Object Text.UTF8Encoding($false)))
}
if ($PSCmdlet.ShouldProcess($serverDestination, 'Deploy broker server script')) { Copy-Item -LiteralPath $serverSource -Destination $serverDestination -Force }
if ($PSCmdlet.ShouldProcess($directories.Client, 'Deploy broker client script')) { Copy-Item -LiteralPath $clientSource -Destination $directories.Client -Force }

$action = New-ScheduledTaskAction -Execute (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') `
    -Argument ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}"' -f $serverDestination) -WorkingDirectory $BrokerRoot
$principal = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -MultipleInstances Queue -ExecutionTimeLimit (New-TimeSpan -Minutes 30) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
if ($PSCmdlet.ShouldProcess($TaskName, 'Register scheduled task')) {
    Register-ScheduledTask -TaskName $TaskName -Action $action -Principal $principal -Settings $settings -Force `
        -Description 'Restricted SYSTEM broker for one fixed disposable-fixture VHDX reader test. Never restores or opens a physical disk.' | Out-Null
    $scheduler = New-Object -ComObject 'Schedule.Service'
    $scheduler.Connect()
    $scheduler.GetFolder('\').GetTask("\$TaskName").SetSecurityDescriptor(('O:BAG:SYD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;GRGX;;;{0})' -f $technicianSid.Value), 0)
}

Write-Host "[OK] Broker installed at $BrokerRoot" -ForegroundColor Green
Write-Host "[OK] Scheduled task '$TaskName' runs as SYSTEM on demand." -ForegroundColor Green
Write-Host ''
Write-Host 'Verify with (no elevation required):' -ForegroundColor Cyan
Write-Host "  & '$(Join-Path $directories.Client 'Invoke-ElevatedHostQualification.ps1')'"
