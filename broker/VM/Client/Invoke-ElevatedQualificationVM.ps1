#requires -Version 5.1

<#
.SYNOPSIS
Submits an allowlisted Hyper-V qualification-VM operation to the SYSTEM broker.

.DESCRIPTION
Thin, unelevated client for broker/VM/Invoke-CodexQualificationVMBroker.ps1.
Every operation is scoped server-side to the fixed 'WinPE-Qualification' VM;
this client never sends a VM name.

.EXAMPLE
.\Invoke-ElevatedQualificationVM.ps1 -Operation Get-VM

.EXAMPLE
.\Invoke-ElevatedQualificationVM.ps1 -Operation Set-VMDvdDrive -IsoPath 'C:\Dev\winpe-recovery-platform\dist\WinPE-Recovery.iso'

.EXAMPLE
.\Invoke-ElevatedQualificationVM.ps1 -Operation Set-VMFirmware

.EXAMPLE
.\Invoke-ElevatedQualificationVM.ps1 -Operation Start-VM

.EXAMPLE
.\Invoke-ElevatedQualificationVM.ps1 -Operation Stop-VM

.EXAMPLE
.\Invoke-ElevatedQualificationVM.ps1 -Operation New-VHD -FileName 'run-0001.vhdx' -SizeBytes 1073741824

.EXAMPLE
.\Invoke-ElevatedQualificationVM.ps1 -Operation Add-VMHardDiskDrive -FileName 'run-0001.vhdx'

.EXAMPLE
.\Invoke-ElevatedQualificationVM.ps1 -Operation Mount-VHD -FileName 'run-0001.vhdx'

.EXAMPLE
.\Invoke-ElevatedQualificationVM.ps1 -Operation Get-VhdLogListing -FileName 'run-0001.vhdx' -RelativePath 'RecoveryEvidence'

.EXAMPLE
.\Invoke-ElevatedQualificationVM.ps1 -Operation Get-VhdLogContent -FileName 'run-0001.vhdx' -RelativePath 'RecoveryEvidence\recovery-analytics-1.json'

.EXAMPLE
.\Invoke-ElevatedQualificationVM.ps1 -Operation Checkpoint-VM -SnapshotName 'clean-boot'

.EXAMPLE
.\Invoke-ElevatedQualificationVM.ps1 -Operation Get-VMConsoleScreenshot

.EXAMPLE
.\Invoke-ElevatedQualificationVM.ps1 -Operation Send-VMKeyboardText -Text 'Dump Analytics'

.EXAMPLE
.\Invoke-ElevatedQualificationVM.ps1 -Operation Send-VMKeyboardKey -KeyName ENTER
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet(
        'Get-VM',
        'Get-VMDvdDrive',
        'Get-VMHardDiskDrive',
        'Get-VMFirmware',
        'Get-QualificationLogDisk',
        'Export-QualificationLogFiles',
        'Set-VMDvdDrive',
        'Set-VMFirmware',
        'Start-VM',
        'Start-VMFromDvd',
        'Stop-VM',
        'Restart-VM',
        'New-VHD',
        'Add-VMHardDiskDrive',
        'Remove-VMHardDiskDrive',
        'Remove-LogDiskFile',
        'Mount-VHD',
        'Dismount-VHD',
        'Get-MountedVhdVolume',
        'Get-VhdLogListing',
        'Get-VhdLogContent',
        'Copy-VhdLogFile',
        'Checkpoint-VM',
        'Get-VMSnapshot',
        'Restore-VMSnapshot',
        'Get-VMConsoleScreenshot',
        'Send-VMKeyboardText',
        'Send-VMKeyboardKey',
        'Send-VMCtrlAltDel'
    )]
    [string]$Operation,

    [string]$IsoPath,

    [string]$FileName,

    [long]$SizeBytes,

    [string]$RelativePath,

    [string]$SnapshotName,

    [string]$Text,

    [string]$KeyName,

    [ValidateRange(5, 3600)]
    [int]$TimeoutSeconds = 120
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$BrokerRoot = 'C:\ProgramData\CodexQualificationVM'
$QueueRoot = Join-Path $BrokerRoot 'Queue'
$ResultRoot = Join-Path $BrokerRoot 'Results'
$TaskName = 'Codex WinPE Qualification VM Broker'

$requiredByOperation = @{
    'Set-VMDvdDrive' = @('IsoPath')
    'New-VHD' = @('FileName', 'SizeBytes')
    'Add-VMHardDiskDrive' = @('FileName')
    'Remove-VMHardDiskDrive' = @('FileName')
    'Remove-LogDiskFile' = @('FileName')
    'Mount-VHD' = @('FileName')
    'Dismount-VHD' = @('FileName')
    'Get-MountedVhdVolume' = @('FileName')
    'Get-VhdLogListing' = @('FileName')
    'Get-VhdLogContent' = @('FileName', 'RelativePath')
    'Copy-VhdLogFile' = @('FileName', 'RelativePath')
    'Checkpoint-VM' = @('SnapshotName')
    'Restore-VMSnapshot' = @('SnapshotName')
    'Send-VMKeyboardText' = @('Text')
    'Send-VMKeyboardKey' = @('KeyName')
}

$optionalByOperation = @{
    'Get-VhdLogListing' = @('RelativePath')
}

$allParameterNames = @('IsoPath', 'FileName', 'SizeBytes', 'RelativePath', 'SnapshotName', 'Text', 'KeyName')

$allowedParameters = @{}
foreach ($name in $allParameterNames) { $allowedParameters[$name] = $false }
foreach ($name in $requiredByOperation[$Operation]) { $allowedParameters[$name] = $true }
foreach ($name in $optionalByOperation[$Operation]) { $allowedParameters[$name] = $true }

foreach ($required in $requiredByOperation[$Operation]) {
    if (-not $PSBoundParameters.ContainsKey($required)) {
        throw "$Operation requires -$required."
    }
}
foreach ($name in $allParameterNames) {
    if ($PSBoundParameters.ContainsKey($name) -and -not $allowedParameters[$name]) {
        throw "$Operation does not accept -$name."
    }
}

if ($PSBoundParameters.ContainsKey('FileName') -and $FileName -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,119}\.vhdx$') {
    throw 'FileName must be a bare *.vhdx filename with no path separators.'
}

foreach ($requiredDirectory in @($QueueRoot, $ResultRoot)) {
    if (-not (Test-Path -LiteralPath $requiredDirectory -PathType Container)) {
        throw "The qualification VM broker is not installed or is incomplete: $requiredDirectory"
    }
}

$requestId = [guid]::NewGuid().ToString('D')
$requestPath = Join-Path $QueueRoot "$requestId.request.json"
$temporaryRequestPath = Join-Path $QueueRoot ('.{0}.{1}.tmp' -f $requestId, [guid]::NewGuid().ToString('N'))
$resultPath = Join-Path $ResultRoot "$requestId.result.json"

$request = [ordered]@{
    Id = $requestId
    Operation = $Operation
    CreatedAt = [DateTimeOffset]::UtcNow.ToString('o')
}

if ($PSBoundParameters.ContainsKey('IsoPath')) { $request['IsoPath'] = $IsoPath }
if ($PSBoundParameters.ContainsKey('FileName')) { $request['FileName'] = $FileName }
if ($PSBoundParameters.ContainsKey('SizeBytes')) { $request['SizeBytes'] = $SizeBytes }
if ($PSBoundParameters.ContainsKey('RelativePath')) { $request['RelativePath'] = $RelativePath }
if ($PSBoundParameters.ContainsKey('SnapshotName')) { $request['SnapshotName'] = $SnapshotName }
if ($PSBoundParameters.ContainsKey('Text')) { $request['Text'] = $Text }
if ($PSBoundParameters.ContainsKey('KeyName')) { $request['KeyName'] = $KeyName }

$utf8WithoutBom = New-Object Text.UTF8Encoding($false)

try {
    $json = $request | ConvertTo-Json -Depth 4
    [IO.File]::WriteAllText($temporaryRequestPath, $json, $utf8WithoutBom)

    # Publishing by rename means the broker never observes a partial JSON file.
    [IO.File]::Move($temporaryRequestPath, $requestPath)

    try {
        Start-ScheduledTask -TaskName $TaskName -ErrorAction Stop
    }
    catch {
        throw "The request was queued as $requestId, but the scheduled task could not be started. Re-run the installer or verify that this account has read/execute permission on '$TaskName'. $($_.Exception.Message)"
    }

    $stopwatch = [Diagnostics.Stopwatch]::StartNew()
    while (-not (Test-Path -LiteralPath $resultPath -PathType Leaf)) {
        if ($stopwatch.Elapsed.TotalSeconds -ge $TimeoutSeconds) {
            throw "Timed out after $TimeoutSeconds seconds waiting for '$Operation'. The queued request Id is $requestId; it may still complete later."
        }

        Start-Sleep -Milliseconds 250
    }

    $resultText = [IO.File]::ReadAllText($resultPath, [Text.Encoding]::UTF8)
    $result = $resultText | ConvertFrom-Json -ErrorAction Stop

    if (-not ([string]$result.Id).Equals($requestId, [StringComparison]::OrdinalIgnoreCase)) {
        throw "The broker returned a mismatched result Id for request $requestId."
    }

    if (-not [bool]$result.Success) {
        $errorMessage = "Qualification VM operation '$Operation' failed with exit code $($result.ExitCode): $($result.Error)"
        $exception = New-Object Exception($errorMessage)
        $exception.Data['BrokerResult'] = $result
        throw $exception
    }

    return $result
}
finally {
    if (Test-Path -LiteralPath $temporaryRequestPath) {
        Remove-Item -LiteralPath $temporaryRequestPath -Force -ErrorAction SilentlyContinue
    }
}
