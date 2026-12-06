#requires -Version 5.1

<#
.SYNOPSIS
Submits an allowlisted WinPE operation to the SYSTEM elevation broker.

.EXAMPLE
.\Invoke-ElevatedScout.ps1 -Operation Mount-Wim -ImagePath 'E:\windows-pe.wim' -MountPath 'C:\WinPE-Recovery-Integration\mount' -Index 1

.EXAMPLE
.\Invoke-ElevatedScout.ps1 -Operation Dismount-Wim-Save -MountPath 'C:\WinPE-Recovery-Integration\mount'

.EXAMPLE
.\Invoke-ElevatedScout.ps1 -Operation Get-WimInfo -ImagePath 'E:\windows-pe.wim'

.EXAMPLE
.\Invoke-ElevatedScout.ps1 -Operation Get-WimInfo -ImagePath 'E:\windows-pe.wim' -Index 1

.EXAMPLE
.\Invoke-ElevatedScout.ps1 -Operation Get-Packages -MountPath 'C:\WinPE-Recovery-Integration\mount'

.EXAMPLE
.\Invoke-ElevatedScout.ps1 -Operation Add-Package -MountPath 'C:\WinPE-Recovery-Integration\mount' -PackagePath 'C:\Program Files (x86)\Windows Kits\10\Assessment and Deployment Kit\Windows Preinstallation Environment\amd64\WinPE_OCs\WinPE-WMI.cab'

.EXAMPLE
.\Invoke-ElevatedScout.ps1 -Operation Get-PackageInfo -PackagePath 'C:\Program Files (x86)\Windows Kits\10\Assessment and Deployment Kit\Windows Preinstallation Environment\amd64\WinPE_OCs\WinPE-WMI.cab'

.EXAMPLE
.\Invoke-ElevatedScout.ps1 -Operation Set-ScoutStartnet -MountPath 'C:\WinPE-Recovery-Integration\mount'
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet(
        'Mount-Wim',
        'Dismount-Wim-Save',
        'Dismount-Wim-Discard',
        'Cleanup-Wim',
        'Get-MountedWim',
        'Get-WimInfo',
        'Get-Packages',
        'Add-Package',
        'Get-PackageInfo',
        'Set-ScoutStartnet',
        'Set-ScoutWinpeshl',
        'Prepare-WinreWifiSource'
    )]
    [string]$Operation,

    [string]$ImagePath,

    [string]$MountPath,

    [switch]$SuppressWinreShell,

    [Alias('PackagePaths')]
    [string[]]$PackagePath,

    [ValidateRange(1, 1000)]
    [int]$Index = 1,

    [ValidateRange(5, 14400)]
    [int]$TimeoutSeconds = 7200
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$BrokerRoot = 'C:\ProgramData\EvacScoutElevation'
$QueueRoot = Join-Path $BrokerRoot 'Queue'
$ResultRoot = Join-Path $BrokerRoot 'Results'
$TaskName = 'EVAC Scout Elevation Broker'

if ($SuppressWinreShell -and $Operation -ne 'Set-ScoutStartnet') {
    throw 'SuppressWinreShell is only valid for fixed Scout startup.'
}
switch ($Operation) {
    'Prepare-WinreWifiSource' {
        foreach ($key in @('ImagePath','MountPath','PackagePath','Index','SuppressWinreShell')) {
            if ($PSBoundParameters.ContainsKey($key)) { throw 'Prepare-WinreWifiSource takes no operation arguments.' }
        }
    }
    'Mount-Wim' {
        if ([string]::IsNullOrWhiteSpace($ImagePath)) {
            throw 'Mount-Wim requires -ImagePath.'
        }
        if ([string]::IsNullOrWhiteSpace($MountPath)) {
            throw 'Mount-Wim requires -MountPath.'
        }
    }

    { $_ -in @('Dismount-Wim-Save', 'Dismount-Wim-Discard', 'Get-Packages', 'Set-ScoutStartnet', 'Set-ScoutWinpeshl') } {
        if ([string]::IsNullOrWhiteSpace($MountPath)) {
            throw "$Operation requires -MountPath."
        }
        if ($Operation -in @('Set-ScoutStartnet', 'Set-ScoutWinpeshl')) {
            foreach ($unsupportedParameter in @('ImagePath', 'PackagePath', 'Index')) {
                if ($PSBoundParameters.ContainsKey($unsupportedParameter)) {
                    throw "Set-ScoutStartnet accepts only -MountPath; -$unsupportedParameter is not allowed."
                }
            }
        }
    }

    'Get-WimInfo' {
        if ([string]::IsNullOrWhiteSpace($ImagePath)) {
            throw 'Get-WimInfo requires -ImagePath.'
        }
        foreach ($unsupportedParameter in @('MountPath', 'PackagePath')) {
            if ($PSBoundParameters.ContainsKey($unsupportedParameter)) {
                throw "Get-WimInfo accepts only -ImagePath and an optional -Index; -$unsupportedParameter is not allowed."
            }
        }
    }

    'Add-Package' {
        if ([string]::IsNullOrWhiteSpace($MountPath)) {
            throw 'Add-Package requires -MountPath.'
        }
        if ($null -eq $PackagePath -or $PackagePath.Count -lt 1 -or $PackagePath.Count -gt 100) {
            throw 'Add-Package requires between 1 and 100 explicit -PackagePath values.'
        }
        foreach ($path in $PackagePath) {
            if ([string]::IsNullOrWhiteSpace($path)) {
                throw 'Every Add-Package -PackagePath value must be a non-empty string.'
            }
        }
    }

    'Get-PackageInfo' {
        if ($null -eq $PackagePath -or $PackagePath.Count -ne 1 -or [string]::IsNullOrWhiteSpace($PackagePath[0])) {
            throw 'Get-PackageInfo requires exactly one explicit -PackagePath value.'
        }
    }
}

foreach ($requiredDirectory in @($QueueRoot, $ResultRoot)) {
    if (-not (Test-Path -LiteralPath $requiredDirectory -PathType Container)) {
        throw "The elevation broker is not installed or is incomplete: $requiredDirectory"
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

switch ($Operation) {
    'Mount-Wim' {
        $request['ImagePath'] = $ImagePath
        $request['MountPath'] = $MountPath
        $request['Index'] = $Index
    }
    { $_ -in @('Dismount-Wim-Save', 'Dismount-Wim-Discard', 'Get-Packages', 'Set-ScoutStartnet', 'Set-ScoutWinpeshl') } {
        $request['MountPath'] = $MountPath
    }
    'Get-WimInfo' {
        $request['ImagePath'] = $ImagePath
        if ($PSBoundParameters.ContainsKey('Index')) {
            $request['Index'] = $Index
        }
    }
    'Add-Package' {
        $request['MountPath'] = $MountPath
        $request['PackagePaths'] = @($PackagePath)
    }
    'Get-PackageInfo' {
        $request['PackagePaths'] = @($PackagePath)
    }
}

if ($SuppressWinreShell) { $request['SuppressWinreShell'] = $true }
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
        $errorMessage = "Elevated WinPE operation '$Operation' failed with exit code $($result.ExitCode): $($result.Error)"
        $exception = New-Object Exception($errorMessage)
        $exception.Data['BrokerResult'] = $result
        throw $exception
    }

    # Return the complete structured result for another caller.
    return $result
}
finally {
    if (Test-Path -LiteralPath $temporaryRequestPath) {
        Remove-Item -LiteralPath $temporaryRequestPath -Force -ErrorAction SilentlyContinue
    }
}
