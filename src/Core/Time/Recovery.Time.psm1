#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:RecoveryTimeState = $null

function Get-RecoverySystemClockSnapshot {
    [CmdletBinding()]
    param()

    $local = [DateTime]::Now
    $utc = [DateTime]::UtcNow
    $zone = [TimeZoneInfo]::Local
    return [pscustomobject][ordered]@{
        LocalTime = $local
        UtcTime = $utc
        TimeZoneId = $zone.Id
        UtcOffsetMinutes = [int]$zone.GetUtcOffset($local).TotalMinutes
        DaylightSavingActive = [bool]$zone.IsDaylightSavingTime($local)
    }
}

function Test-RecoveryTimeNetworkAvailable {
    [CmdletBinding()]
    param()

    try {
        $getNetAdapter = Get-Command Get-NetAdapter -ErrorAction SilentlyContinue
        if ($null -ne $getNetAdapter) {
            return @(& $getNetAdapter -ErrorAction Stop | Where-Object {
                    [string]$_.Status -eq 'Up'
                }).Count -gt 0
        }
        $getCim = Get-Command Get-CimInstance -ErrorAction SilentlyContinue
        if ($null -ne $getCim) {
            return @(& $getCim -ClassName Win32_NetworkAdapterConfiguration `
                    -Filter 'IPEnabled = TRUE' -ErrorAction Stop).Count -gt 0
        }
    }
    catch {
        return $false
    }
    return $false
}

function Invoke-RecoveryTimeSynchronization {
    [CmdletBinding()]
    param()

    $command = Get-Command w32tm.exe -ErrorAction SilentlyContinue
    if ($null -eq $command) {
        return [pscustomobject][ordered]@{
            Attempted = $false; Succeeded = $false
            Mechanism = $null
            Detail = 'w32tm.exe is unavailable in this runtime.'
        }
    }
    $output = @(& $command.Source '/resync' '/force' 2>&1)
    $exitCode = $LASTEXITCODE
    return [pscustomobject][ordered]@{
        Attempted = $true
        Succeeded = $exitCode -eq 0
        Mechanism = 'WindowsTimeService'
        Detail = (($output | ForEach-Object { [string]$_ }) -join ' ').Trim()
    }
}

function Set-RecoveryRuntimeTimeZone {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][string]$TimeZoneId)

    [void][TimeZoneInfo]::FindSystemTimeZoneById($TimeZoneId)
    $setTimeZone = Get-Command Set-TimeZone -ErrorAction SilentlyContinue
    if ($null -ne $setTimeZone) {
        & $setTimeZone -Id $TimeZoneId -ErrorAction Stop
        [TimeZoneInfo]::ClearCachedData()
        return
    }
    $tzutil = Get-Command tzutil.exe -ErrorAction SilentlyContinue
    if ($null -eq $tzutil) {
        throw 'Neither Set-TimeZone nor tzutil.exe is available; offline timezone context cannot be applied.'
    }
    $output = @(& $tzutil.Source '/s' $TimeZoneId 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw "tzutil.exe rejected timezone '$TimeZoneId': $($output -join ' ')"
    }
    [TimeZoneInfo]::ClearCachedData()
}

function Get-RecoveryOfflineWindowsCandidates {
    [CmdletBinding()]
    param()

    $runtimeRoot = [IO.Path]::GetPathRoot([string]$env:SystemRoot)
    return @(Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue |
        ForEach-Object {
            $root = [string]$_.Root
            if ([string]::IsNullOrWhiteSpace($root) -or
                    [string]::Equals($root, $runtimeRoot,
                        [StringComparison]::OrdinalIgnoreCase)) { return }
            $hive = Join-Path $root 'Windows\System32\config\SYSTEM'
            if ([IO.File]::Exists($hive)) {
                [pscustomobject][ordered]@{
                    WindowsRoot = Join-Path $root 'Windows'
                    SystemHivePath = $hive
                }
            }
        })
}

function Read-RecoveryOfflineWindowsTimeZoneId {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][string]$SystemHivePath)

    $reg = Get-Command reg.exe -ErrorAction Stop
    $keyName = 'RECOVERY_TIME_{0}' -f ([Guid]::NewGuid().ToString('N'))
    $loaded = $false
    try {
        $loadOutput = @(& $reg.Source 'LOAD' "HKLM\$keyName" `
                $SystemHivePath 2>&1)
        if ($LASTEXITCODE -ne 0) {
            throw "reg.exe could not load the offline SYSTEM hive: $($loadOutput -join ' ')"
        }
        $loaded = $true
        $select = Get-ItemProperty `
            -LiteralPath "Registry::HKEY_LOCAL_MACHINE\$keyName\Select" `
            -Name Current -ErrorAction Stop
        $controlSet = 'ControlSet{0:D3}' -f [int]$select.Current
        $zone = Get-ItemProperty `
            -LiteralPath "Registry::HKEY_LOCAL_MACHINE\$keyName\$controlSet\Control\TimeZoneInformation" `
            -Name TimeZoneKeyName -ErrorAction Stop
        $id = ([string]$zone.TimeZoneKeyName).Trim([char]0).Trim()
        if ([string]::IsNullOrWhiteSpace($id)) {
            throw 'The offline TimeZoneKeyName value is empty.'
        }
        [void][TimeZoneInfo]::FindSystemTimeZoneById($id)
        return $id
    }
    finally {
        if ($loaded) {
            $unloadOutput = @(& $reg.Source 'UNLOAD' "HKLM\$keyName" 2>&1)
            if ($LASTEXITCODE -ne 0) {
                Write-Warning "Could not unload temporary offline registry key HKLM\$keyName`: $($unloadOutput -join ' ')"
            }
        }
    }
}

function Resolve-RecoveryOfflineWindowsTimeZoneContext {
    [CmdletBinding()]
    param()

    $candidates = @(Get-RecoveryOfflineWindowsCandidates)
    if ($candidates.Count -eq 0) {
        return [pscustomobject][ordered]@{
            State = 'NoInstallationDetected'; TimeZoneId = $null
            WindowsRoot = $null; Detail = 'No offline Windows SYSTEM hive was detected.'
        }
    }
    if ($candidates.Count -ne 1) {
        return [pscustomobject][ordered]@{
            State = 'AmbiguousInstallations'; TimeZoneId = $null
            WindowsRoot = $null
            Detail = "$($candidates.Count) offline Windows installations were detected; none was selected automatically."
        }
    }
    try {
        $id = Read-RecoveryOfflineWindowsTimeZoneId `
            -SystemHivePath $candidates[0].SystemHivePath
        return [pscustomobject][ordered]@{
            State = 'Detected'; TimeZoneId = $id
            WindowsRoot = $candidates[0].WindowsRoot
            Detail = 'Timezone context was read without modifying offline Windows.'
        }
    }
    catch {
        return [pscustomobject][ordered]@{
            State = 'AssessmentFailed'; TimeZoneId = $null
            WindowsRoot = $candidates[0].WindowsRoot
            Detail = $_.Exception.Message
        }
    }
}

function Get-RecoveryTimeConfigurationValue {
    param (
        [AllowNull()][System.Collections.IDictionary]$Configuration,
        [Parameter(Mandatory)][string]$Name,
        [AllowNull()][object]$Default
    )

    if ($null -eq $Configuration -or -not $Configuration.Contains('Time')) {
        return $Default
    }
    $time = $Configuration['Time']
    if (-not ($time -is [System.Collections.IDictionary]) -or
            -not $time.Contains($Name)) {
        return $Default
    }
    return $time[$Name]
}

function Initialize-RecoveryTime {
    [CmdletBinding()]
    param (
        [AllowNull()][System.Collections.IDictionary]$Configuration,
        [string]$OfflineWindowsTimeZoneId,
        [switch]$Force
    )

    if ($null -ne $script:RecoveryTimeState -and -not $Force) {
        return $script:RecoveryTimeState
    }
    $pre = Get-RecoverySystemClockSnapshot
    $warnings = New-Object System.Collections.Generic.List[string]
    $networkAvailable = Test-RecoveryTimeNetworkAvailable
    $syncEnabled = [bool](Get-RecoveryTimeConfigurationValue `
        -Configuration $Configuration -Name NetworkSynchronizationEnabled `
        -Default $true)
    $sync = [pscustomobject][ordered]@{
        Attempted = $false; Succeeded = $false; Mechanism = $null
        Detail = $(if (-not $syncEnabled) {
                'Network synchronization is disabled by configuration.'
            }
            elseif (-not $networkAvailable) {
                'No usable network interface was detected.'
            }
            else { 'No supported synchronization mechanism was attempted.' })
    }
    if ($syncEnabled -and $networkAvailable) {
        try { $sync = Invoke-RecoveryTimeSynchronization }
        catch {
            $sync = [pscustomobject][ordered]@{
                Attempted = $true; Succeeded = $false; Mechanism = $null
                Detail = $_.Exception.Message
            }
        }
    }

    $offlineContext = [pscustomobject][ordered]@{
        State = 'NotNeeded'; TimeZoneId = $null; WindowsRoot = $null
        Detail = 'Authoritative network time was established.'
    }
    if (-not $sync.Succeeded -and
            [string]::IsNullOrWhiteSpace($OfflineWindowsTimeZoneId)) {
        $offlineContext = Resolve-RecoveryOfflineWindowsTimeZoneContext
        if (-not [string]::IsNullOrWhiteSpace([string]$offlineContext.TimeZoneId)) {
            $OfflineWindowsTimeZoneId = [string]$offlineContext.TimeZoneId
        }
    }
    elseif (-not $sync.Succeeded) {
        $offlineContext = [pscustomobject][ordered]@{
            State = 'ProvidedByCaller'; TimeZoneId = $OfflineWindowsTimeZoneId
            WindowsRoot = $null; Detail = 'Timezone context was supplied by the caller.'
        }
    }
    $offlineZoneState = [string]$offlineContext.State
    if (-not $sync.Succeeded -and
            -not [string]::IsNullOrWhiteSpace($OfflineWindowsTimeZoneId)) {
        try {
            Set-RecoveryRuntimeTimeZone -TimeZoneId $OfflineWindowsTimeZoneId
            $offlineZoneState = 'Applied'
        }
        catch {
            $offlineZoneState = 'MalformedOrUnsupported'
            $warnings.Add("Offline Windows timezone context was rejected: $($_.Exception.Message)")
        }
    }

    $post = Get-RecoverySystemClockSnapshot
    $plausible = $post.UtcTime.Year -ge 2020 -and $post.UtcTime.Year -le 2100
    $source = 'SystemClock'
    $confidence = 'Untrusted'
    if ($sync.Succeeded) {
        $source = 'AuthoritativeNetworkTime'
        $confidence = 'Authoritative'
    }
    elseif ($offlineZoneState -eq 'Applied') {
        $source = 'SystemClockWithOfflineWindowsTimeZone'
        $confidence = 'TimezoneContextOnly'
    }
    elseif ($plausible) {
        $confidence = 'PlausibleUnvalidated'
    }
    if (-not $sync.Succeeded) {
        $warnings.Add('System time could not be validated. Evidence timestamps may be inaccurate.')
    }
    if (-not $plausible) {
        $warnings.Add("The runtime clock is implausible: $($post.UtcTime.ToString('o')).")
    }

    $script:RecoveryTimeState = [pscustomobject][ordered]@{
        Initialized = $true
        LocalTime = $post.LocalTime
        UtcTime = $post.UtcTime
        TimeZoneId = $post.TimeZoneId
        UtcOffsetMinutes = $post.UtcOffsetMinutes
        DaylightSavingActive = $post.DaylightSavingActive
        TimeSource = $source
        TimeSourceConfidence = $confidence
        SynchronizationAttempted = [bool]$sync.Attempted
        SynchronizationSucceeded = [bool]$sync.Succeeded
        SynchronizationMechanism = $sync.Mechanism
        SynchronizationDetail = $sync.Detail
        NetworkAvailable = $networkAvailable
        OfflineWindowsTimeZoneState = $offlineZoneState
        OfflineWindowsTimeZoneId = $offlineContext.TimeZoneId
        OfflineWindowsRoot = $offlineContext.WindowsRoot
        OfflineWindowsTimeZoneDetail = $offlineContext.Detail
        PreCorrectionLocalTime = $pre.LocalTime
        PreCorrectionUtcTime = $pre.UtcTime
        PostCorrectionLocalTime = $post.LocalTime
        PostCorrectionUtcTime = $post.UtcTime
        ClockPlausible = $plausible
        TimestampsTrusted = $confidence -eq 'Authoritative'
        Warnings = $warnings.ToArray()
    }
    return $script:RecoveryTimeState
}

function Get-RecoveryTimeStatus {
    [CmdletBinding()]
    param()

    if ($null -eq $script:RecoveryTimeState) {
        return Initialize-RecoveryTime -Configuration $null
    }
    $snapshot = Get-RecoverySystemClockSnapshot
    $script:RecoveryTimeState.LocalTime = $snapshot.LocalTime
    $script:RecoveryTimeState.UtcTime = $snapshot.UtcTime
    return $script:RecoveryTimeState
}

function Get-RecoveryUtcNow {
    [CmdletBinding()]
    param()
    return [DateTime]::UtcNow
}

function Get-RecoveryLocalNow {
    [CmdletBinding()]
    param()
    return [DateTime]::Now
}

function Get-RecoveryTimestamp {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Format)
    return (Get-RecoveryUtcNow).ToString($Format, [Globalization.CultureInfo]::InvariantCulture)
}

Export-ModuleMember -Function @(
    'Get-RecoveryLocalNow'
    'Get-RecoveryTimestamp'
    'Get-RecoveryTimeStatus'
    'Get-RecoveryUtcNow'
    'Initialize-RecoveryTime'
)
