#requires -Version 5.1
#requires -RunAsAdministrator
#requires -PSEdition Desktop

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
Removes the scheduled task and retains broker files/requests without recursive cleanup.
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

. (Join-Path $PSScriptRoot 'HostBrokerProtection.ps1')

if($Uninstall){
    if(-not $PSCmdlet.ShouldProcess($TaskName,'Unregister host qualification task; retain broker files and requests')){return}
    $existing=Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if($existing -and $existing.State -eq 'Running'){throw 'Wait for the current fixture test to finish before uninstalling.'}
    if($existing){Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false}
    Write-Host '[OK] Task removed. Broker files and queued requests were retained; no recursive cleanup was attempted.'
    return
}
foreach($source in @($serverSource,$clientSource,(Join-Path $hostRoot 'HostBrokerProtection.ps1'),(Join-Path $hostRoot 'HostBrokerPathGuard.cs'))+$payloadSources){
    if(-not(Test-Path -LiteralPath $source -PathType Leaf)){throw "Required source file was not found: $source"}
}
$technicianSid=([Security.Principal.NTAccount]::new($TechnicianAccount)).Translate([Security.Principal.SecurityIdentifier])
$readOnly=[Security.AccessControl.FileSystemRights]'ReadAndExecute,Synchronize'
$modify=[Security.AccessControl.FileSystemRights]'Modify,Synchronize'
$deploymentStarted=$false
$guards=$null;$newGuards=[Collections.Generic.List[IDisposable]]::new()
try{
    # Read-only preflight first: never fix an attacker-owned tree in place.
    $guards=Lock-HostBrokerTree $BrokerRoot
    if(Test-Path -LiteralPath $directories.Payload){
        if(@(Get-ChildItem -LiteralPath $directories.Payload -Force | Where-Object PSIsContainer).Count){throw 'Payload must be flat; refusing directory cleanup.'}
    }
    if(-not $PSCmdlet.ShouldProcess($BrokerRoot,'Install protected broker files and register the SYSTEM qualification task')){return}
    $deploymentStarted=$true
    $existing=Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if($existing){
        Disable-ScheduledTask -TaskName $TaskName | Out-Null
        $taskService=New-Object -ComObject 'Schedule.Service';$taskService.Connect()
        if($taskService.GetFolder('\').GetTask("\$TaskName").GetInstances(0).Count -gt 0){
            Enable-ScheduledTask -TaskName $TaskName | Out-Null
            throw 'A fixture test is running. Wait for it to finish before updating.'
        }
    }
    # .NET Framework creates new directories with their final DACL atomically.
    # If somebody won the name first, inspect it before changing anything else.
    foreach($path in @($BrokerRoot)+@($directories.Values)){
        $rights=if($path -ieq $directories.Queue){$modify}elseif($path -in @($BrokerRoot,$directories.Results,$directories.Logs,$directories.Client)){$readOnly}else{0}
        $acl=New-HostBrokerDirectorySecurity $technicianSid $rights
        if(-not(Test-Path -LiteralPath $path)){
            [void][IO.Directory]::CreateDirectory($path,$acl)
        }
        $newGuards.Add((Open-HostBrokerEntry $path $true))
        Assert-HostBrokerSecurity (Get-Acl -LiteralPath $path) -Queue:($path -ieq $directories.Queue)
        Set-Acl -LiteralPath $path -AclObject $acl
        Assert-HostBrokerSecurity (Get-Acl -LiteralPath $path) -Queue:($path -ieq $directories.Queue)
    }
    # The preflight rejects links, hard links and untrusted file ACLs/owners.
    # Delete only ordinary validated payload files, never recurse.
    foreach($entry in @(Get-ChildItem -LiteralPath $directories.Payload -Force)){
        if($entry.PSIsContainer){throw 'Payload must contain files only.'}
        Assert-HostBrokerFile $entry.FullName
        [IO.File]::Delete($entry.FullName)
    }
    $files=foreach($source in $payloadSources){
        $copied=Join-Path $directories.Payload (Split-Path $source -Leaf)
        Install-HostBrokerFile $source $copied $technicianSid
        [pscustomobject]@{Name=(Split-Path $source -Leaf);Sha256=(Get-FileHash -LiteralPath $copied -Algorithm SHA256).Hash.ToLowerInvariant()}
    }
    $manifestTemporary=Join-Path $directories.Payload ('.manifest-'+[Guid]::NewGuid().ToString('N')+'.tmp')
    try{
        [IO.File]::WriteAllText($manifestTemporary,([ordered]@{SchemaVersion=1;Files=@($files)} | ConvertTo-Json -Depth 4),[Text.UTF8Encoding]::new($false))
        Install-HostBrokerFile $manifestTemporary (Join-Path $directories.Payload 'payload.manifest.json') $technicianSid
    }finally{if([IO.File]::Exists($manifestTemporary)){[IO.File]::Delete($manifestTemporary)}}
    foreach($name in @('HostBrokerProtection.ps1','HostBrokerPathGuard.cs')){
        Install-HostBrokerFile (Join-Path $hostRoot $name) (Join-Path $BrokerRoot $name) $technicianSid
    }
    Install-HostBrokerFile $serverSource $serverDestination $technicianSid
    Install-HostBrokerFile $clientSource (Join-Path $directories.Client (Split-Path $clientSource -Leaf)) $technicianSid -Readable
    $action=New-ScheduledTaskAction -Execute (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -Argument ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}"' -f $serverDestination) -WorkingDirectory $BrokerRoot
    $principal=New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
    $settings=New-ScheduledTaskSettingsSet -MultipleInstances Queue -ExecutionTimeLimit (New-TimeSpan -Minutes 30) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
    Register-ScheduledTask -TaskName $TaskName -Action $action -Principal $principal -Settings $settings -Force -Description 'Restricted fixed disposable-fixture VHDX reader qualification.' | Out-Null
    $scheduler=New-Object -ComObject 'Schedule.Service';$scheduler.Connect()
    $scheduler.GetFolder('\').GetTask("\$TaskName").SetSecurityDescriptor(('O:BAG:SYD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;GRGX;;;{0})' -f $technicianSid.Value),0)
    Write-Host "[OK] Protected host qualification broker installed at $BrokerRoot"
}catch{
    if($deploymentStarted){try{if(Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue){Disable-ScheduledTask -TaskName $TaskName -ErrorAction Stop | Out-Null}}catch{Write-Warning 'Could not disable the qualification task after failed setup.'}}
    # Once deployment starts, leave an existing task disabled on error rather
    # than allowing a partially updated privileged payload to execute.
    throw
}finally{Close-HostBrokerGuards $newGuards;Close-HostBrokerGuards $guards}
