#requires -Version 5.1

<#
.SYNOPSIS
Queues the fixed VHDX reader qualification test and waits for its result.

.DESCRIPTION
Thin unelevated client for broker/Host/Invoke-EvacHostQualificationBroker.ps1.
It accepts no script, path, image or disk: the only operation is
'Test-VhdxReader', which the broker runs against its own disposable fixture.

.EXAMPLE
.\Invoke-ElevatedHostQualification.ps1
#>
[CmdletBinding()]
param (
    [ValidateSet('Test-VhdxReader')][string]$Operation = 'Test-VhdxReader',
    [ValidateRange(5, 900)][int]$TimeoutSeconds = 360
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$BrokerRoot = 'C:\ProgramData\EvacHostQualification'
$QueueRoot = Join-Path $BrokerRoot 'Queue'
$ResultRoot = Join-Path $BrokerRoot 'Results'
$TaskName = 'EVAC Host Qualification Broker'
foreach ($directory in @($QueueRoot, $ResultRoot)) {
    if (-not (Test-Path -LiteralPath $directory -PathType Container)) { throw "The host qualification broker is not installed or is incomplete: $directory" }
}

$requestId = [guid]::NewGuid().ToString('D')
$requestPath = Join-Path $QueueRoot "$requestId.request.json"
$temporaryPath = Join-Path $QueueRoot ('.{0}.{1}.tmp' -f $requestId, [guid]::NewGuid().ToString('N'))
$resultPath = Join-Path $ResultRoot "$requestId.result.json"
$request = [ordered]@{ Id = $requestId; Operation = $Operation; CreatedAt = [DateTimeOffset]::UtcNow.ToString('o') }

try {
    [IO.File]::WriteAllText($temporaryPath, ($request | ConvertTo-Json), (New-Object Text.UTF8Encoding($false)))
    [IO.File]::Move($temporaryPath, $requestPath)
    try { Start-ScheduledTask -TaskName $TaskName -ErrorAction Stop }
    catch { throw "The request was queued as $requestId, but the scheduled task could not be started. Re-run the installer. $($_.Exception.Message)" }

    $stopwatch = [Diagnostics.Stopwatch]::StartNew()
    while (-not (Test-Path -LiteralPath $resultPath -PathType Leaf)) {
        if ($stopwatch.Elapsed.TotalSeconds -ge $TimeoutSeconds) { throw "Timed out after $TimeoutSeconds seconds waiting for '$Operation'. Request Id: $requestId." }
        Start-Sleep -Milliseconds 250
    }
    $result = [IO.File]::ReadAllText($resultPath, [Text.Encoding]::UTF8) | ConvertFrom-Json -ErrorAction Stop
    if (-not ([string]$result.Id).Equals($requestId, [StringComparison]::OrdinalIgnoreCase)) { throw "The broker returned a mismatched result Id for request $requestId." }
    if (-not [bool]$result.Success) {
        $exception = New-Object Exception("Host qualification '$Operation' failed: $($result.Error)")
        $exception.Data['BrokerResult'] = $result
        throw $exception
    }
    return $result
}
finally { if (Test-Path -LiteralPath $temporaryPath) { Remove-Item -LiteralPath $temporaryPath -Force -ErrorAction SilentlyContinue } }
