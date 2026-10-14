#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:RecoveryTimeState = $null

function Get-RecoveryObjectPropertyValue {
    param (
        [AllowNull()][object]$InputObject,
        [Parameter(Mandatory)][string]$Name,
        [AllowNull()][object]$Default = $null
    )
    if ($null -eq $InputObject) { return $Default }
    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) { return $Default }
    return $property.Value
}

function ConvertFrom-RecoveryTimeBias {
    param ([AllowNull()][object]$Value)
    if ($null -eq $Value) { return $null }
    $signed = [int64]$Value
    if ($signed -ge 2147483648 -and $signed -le 4294967295) {
        $signed -= 4294967296
    }
    return [int]$signed
}

function Get-RecoverySystemClockSnapshot {
    [CmdletBinding()]
    param()

    # These are observations from each supported runtime interface, not
    # competing correction sources.
    $getDateValue = Get-Date
    $dateTimeUtcNow = [DateTime]::UtcNow
    $dateTimeOffsetNow = [DateTimeOffset]::Now
    $zone = [TimeZoneInfo]::Local
    $dst = [bool]$zone.IsDaylightSavingTime($dateTimeOffsetNow.LocalDateTime)
    return [pscustomobject][ordered]@{
        RuntimeLocalTime = $dateTimeOffsetNow.LocalDateTime
        RuntimeUtcTime = $dateTimeOffsetNow.UtcDateTime
        RuntimeDateTimeOffset = $dateTimeOffsetNow
        RuntimeDateTimeOffsetText = $dateTimeOffsetNow.ToString(
            'o', [Globalization.CultureInfo]::InvariantCulture)
        GetDateValue = $getDateValue
        DateTimeUtcNow = $dateTimeUtcNow
        TimeZoneId = $zone.Id
        UtcOffsetMinutes = [int]$dateTimeOffsetNow.Offset.TotalMinutes
        DstState = $(if ($dst) { 'Active' } else { 'Inactive' })
        DaylightSavingActive = $dst
    }
}

function Get-RecoverySnapshotOffsetText {
    param ([Parameter(Mandatory)][object]$Snapshot)
    $text = Get-RecoveryObjectPropertyValue `
        $Snapshot 'RuntimeDateTimeOffsetText' $null
    if (-not [string]::IsNullOrWhiteSpace([string]$text)) {
        return [string]$text
    }
    return ([DateTimeOffset]$Snapshot.RuntimeDateTimeOffset).ToString(
        'o', [Globalization.CultureInfo]::InvariantCulture)
}

function Get-RecoveryRuntimeRtcContext {
    [CmdletBinding()]
    param()

    $result = [ordered]@{
        RtcInterpretation = 'Unknown'
        RtcInterpretationState = 'Unavailable'
        RealTimeIsUniversal = $null
        FirmwareClockValue = $null
        FirmwareClockState = 'Unavailable'
        Detail = 'WinPE exposes no supported direct firmware-clock value through this platform.'
    }
    try {
        $key = Get-ItemProperty `
            -LiteralPath 'Registry::HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\TimeZoneInformation' `
            -ErrorAction Stop
        $property = $key.PSObject.Properties['RealTimeIsUniversal']
        if ($null -eq $property) {
            $result.RtcInterpretation = 'LocalTimeDefault'
            $result.RtcInterpretationState = 'RegistryDefault'
            $result.RealTimeIsUniversal = $false
            $result.Detail = 'Runtime registry has no RealTimeIsUniversal value; Windows default local-time RTC interpretation applies.'
        }
        else {
            $isUtc = [int64]$property.Value -eq 1
            $result.RtcInterpretation = $(if ($isUtc) { 'Utc' } else { 'LocalTime' })
            $result.RtcInterpretationState = 'RegistryConfigured'
            $result.RealTimeIsUniversal = $isUtc
            $result.Detail = "Runtime RealTimeIsUniversal=$($property.Value)."
        }
    }
    catch {
        $result.Detail = "Runtime RTC interpretation could not be read: $($_.Exception.Message)"
    }
    return [pscustomobject]$result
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
    catch { return $false }
    return $false
}

function Get-RecoveryNtpEpochUtc {
    # A string cast with a trailing Z is converted to local time by Windows
    # PowerShell. Construct the NTP epoch with an explicit UTC kind instead.
    return [DateTime]::new(1900, 1, 1, 0, 0, 0, [DateTimeKind]::Utc)
}

function Get-RecoverySntpSample {
    <#
    .SYNOPSIS Obtains one validated UTC sample using the dependency-free SNTP wire format.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Server,
        [ValidateRange(250, 10000)][int]$TimeoutMilliseconds = 1500
    )

    $client = New-Object Net.Sockets.UdpClient
    try {
        $client.Client.ReceiveTimeout = $TimeoutMilliseconds
        $client.Client.SendTimeout = $TimeoutMilliseconds
        $client.Connect($Server, 123)
        $request = New-Object byte[] 48
        # LI=0, version=4, client mode=3.
        $request[0] = 0x23
        $sentAt = [DateTime]::UtcNow
        $ntpEpochUtc = Get-RecoveryNtpEpochUtc
        $ntpSeconds = [uint32][Math]::Floor(
            ($sentAt - $ntpEpochUtc).TotalSeconds)
        $ntpFraction = [uint32][Math]::Floor(
            (($sentAt.Ticks % [TimeSpan]::TicksPerSecond) /
                [double][TimeSpan]::TicksPerSecond) * 4294967296.0)
        $sentSeconds = [BitConverter]::GetBytes($ntpSeconds)
        $sentFraction = [BitConverter]::GetBytes($ntpFraction)
        if ([BitConverter]::IsLittleEndian) {
            [Array]::Reverse($sentSeconds); [Array]::Reverse($sentFraction)
        }
        [Array]::Copy($sentSeconds, 0, $request, 40, 4)
        [Array]::Copy($sentFraction, 0, $request, 44, 4)
        [void]$client.Send($request, $request.Length)
        $remote = New-Object Net.IPEndPoint ([Net.IPAddress]::Any), 0
        $response = $client.Receive([ref]$remote)
        $receivedAt = [DateTime]::UtcNow
        if ($response.Length -lt 48) { throw 'SNTP response was shorter than 48 bytes.' }
        for ($originIndex=0; $originIndex -lt 8; $originIndex++) {
            if ($response[24 + $originIndex] -ne $request[40 + $originIndex]) {
                throw 'SNTP response did not echo the request transmit timestamp.'
            }
        }
        $mode = [int]($response[0] -band 0x07)
        $leap = [int](($response[0] -shr 6) -band 0x03)
        $stratum = [int]$response[1]
        if ($mode -notin @(4, 5) -or $leap -eq 3 -or
                $stratum -lt 1 -or $stratum -gt 15) {
            throw "SNTP response was not a synchronized server reply (mode=$mode, leap=$leap, stratum=$stratum)."
        }
        $secondsBytes = New-Object byte[] 4
        $fractionBytes = New-Object byte[] 4
        [Array]::Copy($response, 40, $secondsBytes, 0, 4)
        [Array]::Copy($response, 44, $fractionBytes, 0, 4)
        if ([BitConverter]::IsLittleEndian) {
            [Array]::Reverse($secondsBytes)
            [Array]::Reverse($fractionBytes)
        }
        $seconds = [BitConverter]::ToUInt32($secondsBytes, 0)
        $fraction = [BitConverter]::ToUInt32($fractionBytes, 0)
        if ($seconds -eq 0) { throw 'SNTP response contained no transmit timestamp.' }
        $reference = $ntpEpochUtc.AddSeconds(
            [double]$seconds + ([double]$fraction / 4294967296.0))
        $midpoint = $sentAt.AddTicks([int64](($receivedAt - $sentAt).Ticks / 2))
        return [pscustomobject][ordered]@{
            Server = $Server
            ReferenceUtcTime = $reference
            RuntimeMidpointUtcTime = $midpoint
            Delta = $reference - $midpoint
            RoundTripMilliseconds = [Math]::Round(
                ($receivedAt - $sentAt).TotalMilliseconds, 3)
            Stratum = $stratum
            RemoteEndpoint = [string]$remote
        }
    }
    finally { $client.Dispose() }
}

function Get-RecoveryNetworkTimeReference {
    [CmdletBinding()]
    param (
        [string[]]$Server = @(
            'time.cloudflare.com', 'time.google.com', 'time.windows.com'),
        [ValidateRange(250, 10000)][int]$TimeoutMilliseconds = 1500
    )

    $samples = New-Object System.Collections.Generic.List[object]
    $failures = New-Object System.Collections.Generic.List[string]
    foreach ($name in @($Server | Select-Object -Unique)) {
        try {
            $samples.Add((Get-RecoverySntpSample -Server $name `
                        -TimeoutMilliseconds $TimeoutMilliseconds))
        }
        catch { $failures.Add("$name`: $($_.Exception.Message)") }
    }
    if ($samples.Count -eq 0) {
        throw "No SNTP provider returned a valid response. $($failures -join ' | ')"
    }
    $ordered = @($samples.ToArray() | Sort-Object {
            [double]$_.Delta.TotalMilliseconds
        })
    $selected = $ordered[[int][Math]::Floor(($ordered.Count - 1) / 2)]
    $selectedAt = [DateTime]::UtcNow
    $elapsedSinceSample = $selectedAt - $selected.RuntimeMidpointUtcTime
    $adjustedReference = $selected.ReferenceUtcTime.Add($elapsedSinceSample)
    return [pscustomobject][ordered]@{
        ReferenceUtcTime = $adjustedReference
        RuntimeMidpointUtcTime = $selectedAt
        Delta = $selected.Delta
        SelectedServer = $selected.Server
        Samples = $ordered
        Failures = $failures.ToArray()
        ProviderCount = $ordered.Count
    }
}

function Invoke-RecoveryTimeSynchronization {
    [CmdletBinding()]
    param (
        [ValidateRange(0, 300)][double]$ValidationToleranceSeconds = 5,
        [ValidateRange(1, 365)][double]$MaximumCorrectionDays = 7,
        [AllowNull()][object]$Reference = $null,
        [switch]$ExplicitNetworkSynchronization,
        [string[]]$Server = @(
            'time.cloudflare.com', 'time.google.com', 'time.windows.com'),
        [ValidateRange(250, 10000)][int]$TimeoutMilliseconds = 1500
    )

    $original = Get-RecoverySystemClockSnapshot
    try {
        $reference = if ($null -ne $Reference) { $Reference } else {
            Get-RecoveryNetworkTimeReference -Server $Server `
                -TimeoutMilliseconds $TimeoutMilliseconds
        }
    }
    catch {
        return [pscustomobject][ordered]@{
            Attempted = $true; Succeeded = $false; Mechanism = 'SntpUdp'
            Detail = $_.Exception.Message
            OriginalLocalTime = Get-RecoverySnapshotOffsetText $original
            OriginalUtcTime = $original.RuntimeUtcTime
            ReferenceUtcTime = $null; Delta = $null
            CorrectionAttempted = $false; CorrectionSucceeded = $false
            CorrectedLocalTime = $null; CorrectedUtcTime = $null
            Provider = $null; Samples = @()
        }
    }
    $delta = [TimeSpan]$reference.Delta
    $withinTolerance = [Math]::Abs($delta.TotalSeconds) -le
        $ValidationToleranceSeconds
    $withinPolicy = $ExplicitNetworkSynchronization -or
        [Math]::Abs($delta.TotalDays) -le $MaximumCorrectionDays
    $correctionAttempted = -not $withinTolerance -and $withinPolicy
    $correctionSucceeded = $false
    $detail = $null
    if ($correctionAttempted) {
        try {
            Set-RecoverySystemClockUtc -UtcTime ([DateTime]$reference.ReferenceUtcTime)
            $correctionSucceeded = $true
            $detail = 'Network UTC was validated and the runtime clock was corrected.'
        }
        catch { $detail = "Network UTC was validated, but clock correction failed: $($_.Exception.Message)" }
    }
    elseif (-not $withinPolicy) {
        $detail = ('Network UTC delta {0} exceeded the automatic correction policy of {1} day(s).' -f
            $delta, $MaximumCorrectionDays)
    }
    else { $detail = 'Runtime UTC matched validated network time within tolerance.' }
    $post = Get-RecoverySystemClockSnapshot
    $succeeded = $withinTolerance -or $correctionSucceeded
    return [pscustomobject][ordered]@{
        Attempted = $true; Succeeded = $succeeded; Mechanism = 'SntpUdp'
        Detail = $detail
        OriginalLocalTime = Get-RecoverySnapshotOffsetText $original
        OriginalUtcTime = $original.RuntimeUtcTime
        ReferenceUtcTime = $reference.ReferenceUtcTime
        Delta = $delta
        CorrectionAttempted = $correctionAttempted
        CorrectionSucceeded = $correctionSucceeded
        CorrectedLocalTime = $(if ($correctionSucceeded) {
                Get-RecoverySnapshotOffsetText $post
            } else { $null })
        CorrectedUtcTime = $(if ($correctionSucceeded) {
                $post.RuntimeUtcTime
            } else { $null })
        Provider = $reference.SelectedServer
        Samples = @($reference.Samples)
    }
}

function Invoke-RecoveryTimeZoneUtility {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$TimeZoneId
    )
    $output = @(& $Path '/s' $TimeZoneId 2>&1)
    return [pscustomobject][ordered]@{
        ExitCode = $LASTEXITCODE
        Output = @($output | ForEach-Object { [string]$_ })
    }
}

function Set-RecoveryRuntimeTimeZone {
    <#
    .SYNOPSIS Explicitly changes timezone/display context without setting time.
    .DESCRIPTION
    Time initialization may apply a configured default or offline Windows zone.
    It deliberately
    contains no system-clock setter: timezone context alone cannot authorize an
    absolute clock correction.
    #>
    [CmdletBinding()]
    param ([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$TimeZoneId)

    $pre = Get-RecoverySystemClockSnapshot
    $tzutil = Get-Command tzutil.exe -ErrorAction SilentlyContinue
    if ($null -ne $tzutil) {
        $native = Invoke-RecoveryTimeZoneUtility `
            -Path ([string]$tzutil.Source) -TimeZoneId $TimeZoneId
        if ($native.ExitCode -ne 0) {
            throw "tzutil.exe rejected timezone '$TimeZoneId': $($native.Output -join ' ')"
        }
        $mechanism = 'TimeZoneUtility'
    }
    else {
        $setTimeZone = Get-Command Set-TimeZone -ErrorAction SilentlyContinue
        if ($null -eq $setTimeZone) {
            throw 'Neither tzutil.exe nor Set-TimeZone is available; runtime timezone context cannot be applied.'
        }
        & $setTimeZone -Id $TimeZoneId -ErrorAction Stop
        $mechanism = 'Set-TimeZone'
    }
    [TimeZoneInfo]::ClearCachedData()
    $post = Get-RecoverySystemClockSnapshot
    return [pscustomobject][ordered]@{
        Applied = $true; TimeZoneId = $TimeZoneId; Mechanism = $mechanism
        PreRuntimeUtcTime = $pre.RuntimeUtcTime
        PostRuntimeUtcTime = $post.RuntimeUtcTime
        ClockCorrectionAttempted = $false
        ClockCorrectionApplied = $false
        ClockCorrectionDelta = $null
        ClockCorrectionSource = $null
    }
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

function Read-RecoveryOfflineWindowsTimeContext {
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
            -ErrorAction Stop
        $controlSet = 'ControlSet{0:D3}' -f [int]$select.Current
        $zone = Get-ItemProperty `
            -LiteralPath "Registry::HKEY_LOCAL_MACHINE\$keyName\$controlSet\Control\TimeZoneInformation" `
            -ErrorAction Stop
        $id = ([string](Get-RecoveryObjectPropertyValue $zone 'TimeZoneKeyName' '')).
            Trim([char]0).Trim()
        if ([string]::IsNullOrWhiteSpace($id)) {
            throw 'The offline TimeZoneKeyName value is empty.'
        }
        $realTimeValue = Get-RecoveryObjectPropertyValue `
            -InputObject $zone -Name 'RealTimeIsUniversal' -Default $null
        $dynamicDisabled = Get-RecoveryObjectPropertyValue `
            -InputObject $zone -Name 'DynamicDaylightTimeDisabled' -Default $null
        $timeZone = $null
        try { $timeZone = [TimeZoneInfo]::FindSystemTimeZoneById($id) }
        catch { $timeZone = $null }
        $nowUtc = [DateTime]::UtcNow
        $expectedOffset = $null
        $dstState = $(if ($null -ne $dynamicDisabled -and
                    [int64]$dynamicDisabled -ne 0) { 'Disabled' } else { 'Unknown' })
        if ($null -ne $timeZone) {
            $expectedOffset = [int]$timeZone.GetUtcOffset($nowUtc).TotalMinutes
            if ($dstState -ne 'Disabled') {
                $targetLocal = [TimeZoneInfo]::ConvertTimeFromUtc($nowUtc, $timeZone)
                $dstState = $(if ($timeZone.IsDaylightSavingTime($targetLocal)) {
                        'Active'
                    }
                    else { 'Inactive' })
            }
        }
        return [pscustomobject][ordered]@{
            TimeZoneId = $id
            ExpectedUtcOffsetMinutes = $expectedOffset
            DstState = $dstState
            Bias = ConvertFrom-RecoveryTimeBias (Get-RecoveryObjectPropertyValue $zone 'Bias' $null)
            StandardBias = ConvertFrom-RecoveryTimeBias (Get-RecoveryObjectPropertyValue $zone 'StandardBias' $null)
            DaylightBias = ConvertFrom-RecoveryTimeBias (Get-RecoveryObjectPropertyValue $zone 'DaylightBias' $null)
            ActiveTimeBias = ConvertFrom-RecoveryTimeBias (Get-RecoveryObjectPropertyValue $zone 'ActiveTimeBias' $null)
            DynamicDaylightTimeDisabled = $dynamicDisabled
            RealTimeIsUniversal = $realTimeValue
            RtcInterpretation = $(if ($null -eq $realTimeValue) {
                    'LocalTimeDefault'
                }
                elseif ([int64]$realTimeValue -eq 1) { 'Utc' }
                else { 'LocalTime' })
        }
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

function Read-RecoveryOfflineWindowsTimeZoneId {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][string]$SystemHivePath)
    return [string](Read-RecoveryOfflineWindowsTimeContext `
        -SystemHivePath $SystemHivePath).TimeZoneId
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
        $context = Read-RecoveryOfflineWindowsTimeContext `
            -SystemHivePath $candidates[0].SystemHivePath
        $context | Add-Member -NotePropertyName State -NotePropertyValue 'Detected'
        $context | Add-Member -NotePropertyName WindowsRoot `
            -NotePropertyValue $candidates[0].WindowsRoot
        $context | Add-Member -NotePropertyName Detail `
            -NotePropertyValue 'Timezone, DST, bias, and RTC context were read without modifying offline Windows.'
        return $context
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
            -not $time.Contains($Name)) { return $Default }
    return $time[$Name]
}

function Get-RecoveryIanaTimeZoneMap {
    <#
    .SYNOPSIS
    IANA to Windows time zone identifiers (Unicode CLDR windowsZones primary
    mappings) for the regions this tool is likely to run in. WinPE's .NET cannot
    convert IANA identifiers itself. An identifier missing from this table is
    never guessed: the configured default zone stays in effect.
    #>
    [CmdletBinding()]
    param()

    $map = New-Object 'System.Collections.Generic.Dictionary[string,string]' `
        ([StringComparer]::OrdinalIgnoreCase)
    $pairs = @{
        'Eastern Standard Time' = @('America/New_York', 'America/Detroit',
            'America/Toronto', 'America/Indiana/Indianapolis',
            'America/Kentucky/Louisville', 'America/Nassau')
        'Central Standard Time' = @('America/Chicago', 'America/Winnipeg',
            'America/Menominee', 'America/Indiana/Knox',
            'America/North_Dakota/Center', 'America/Matamoros')
        'Mountain Standard Time' = @('America/Denver', 'America/Edmonton',
            'America/Boise')
        'Pacific Standard Time' = @('America/Los_Angeles', 'America/Vancouver',
            'America/Tijuana')
        'US Mountain Standard Time' = @('America/Phoenix')
        'Alaskan Standard Time' = @('America/Anchorage', 'America/Juneau',
            'America/Sitka', 'America/Nome', 'America/Yakutat')
        'Hawaiian Standard Time' = @('Pacific/Honolulu')
        'Atlantic Standard Time' = @('America/Halifax', 'America/Moncton')
        'Newfoundland Standard Time' = @('America/St_Johns')
        'Canada Central Standard Time' = @('America/Regina')
        'Central Standard Time (Mexico)' = @('America/Mexico_City')
        'SA Western Standard Time' = @('America/Puerto_Rico')
        'E. South America Standard Time' = @('America/Sao_Paulo')
        'Argentina Standard Time' = @('America/Argentina/Buenos_Aires',
            'America/Buenos_Aires')
        'GMT Standard Time' = @('Europe/London', 'Europe/Dublin',
            'Europe/Lisbon')
        'W. Europe Standard Time' = @('Europe/Berlin', 'Europe/Amsterdam',
            'Europe/Rome', 'Europe/Vienna', 'Europe/Stockholm', 'Europe/Oslo',
            'Europe/Zurich')
        'Romance Standard Time' = @('Europe/Paris', 'Europe/Madrid',
            'Europe/Brussels', 'Europe/Copenhagen')
        'Central Europe Standard Time' = @('Europe/Prague', 'Europe/Budapest')
        'Central European Standard Time' = @('Europe/Warsaw')
        'FLE Standard Time' = @('Europe/Helsinki', 'Europe/Kiev', 'Europe/Kyiv')
        'Russian Standard Time' = @('Europe/Moscow')
        'India Standard Time' = @('Asia/Kolkata', 'Asia/Calcutta')
        'China Standard Time' = @('Asia/Shanghai')
        'Singapore Standard Time' = @('Asia/Singapore')
        'Tokyo Standard Time' = @('Asia/Tokyo')
        'Arabian Standard Time' = @('Asia/Dubai')
        'AUS Eastern Standard Time' = @('Australia/Sydney', 'Australia/Melbourne')
        'W. Australia Standard Time' = @('Australia/Perth')
        'New Zealand Standard Time' = @('Pacific/Auckland')
        'UTC' = @('UTC', 'Etc/UTC')
    }
    foreach ($windowsId in $pairs.Keys) {
        foreach ($iana in $pairs[$windowsId]) { $map[$iana] = $windowsId }
    }
    return $map
}

function ConvertTo-RecoveryWindowsTimeZoneId {
    [CmdletBinding()]
    param ([AllowNull()][string]$IanaId)

    if ([string]::IsNullOrWhiteSpace($IanaId)) { return $null }
    $windowsId = $null
    if (-not (Get-RecoveryIanaTimeZoneMap).TryGetValue($IanaId.Trim(), [ref]$windowsId)) {
        return $null
    }
    try {
        [void][TimeZoneInfo]::FindSystemTimeZoneById($windowsId)
        return $windowsId
    }
    catch { return $null }
}

function Invoke-RecoveryTimeZoneLookupRequest {
    <#
    .SYNOPSIS
    One bounded HTTPS GET that returns at most 4 KiB of response text.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][string]$Uri,
        [int]$TimeoutMilliseconds = 3000
    )

    # WinPE's .NET defaults can omit TLS 1.2.
    [Net.ServicePointManager]::SecurityProtocol =
        [Net.ServicePointManager]::SecurityProtocol -bor
        [Net.SecurityProtocolType]::Tls12
    $request = [Net.HttpWebRequest]::Create($Uri)
    $request.Method = 'GET'
    $request.Timeout = $TimeoutMilliseconds
    $request.ReadWriteTimeout = $TimeoutMilliseconds
    $request.UserAgent = 'WinPE-Recovery-Platform'
    $request.Proxy = $null
    $response = $request.GetResponse()
    try {
        $reader = New-Object IO.StreamReader($response.GetResponseStream())
        try {
            $buffer = New-Object char[] 4096
            $count = $reader.Read($buffer, 0, $buffer.Length)
            if ($count -le 0) { return '' }
            return -join $buffer[0..($count - 1)]
        }
        finally { $reader.Dispose() }
    }
    finally { $response.Dispose() }
}

function Resolve-RecoveryNetworkTimeZone {
    <#
    .SYNOPSIS
    Determines the local display time zone from the network, if possible.

    .DESCRIPTION
    Asks a public IP-location service for the connection's IANA zone and maps
    it to a Windows zone. The request carries no data from this machine; the
    service sees only the public IP address of the connection, which is not
    logged or retained here. The result is display context only and never
    adjusts the clock. Returns State Detected, Unmapped, Unavailable or Disabled.
    #>
    [CmdletBinding()]
    param ([AllowNull()][System.Collections.IDictionary]$Configuration)

    $result = [ordered]@{
        State = 'Unavailable'; IanaId = $null; TimeZoneId = $null
        Source = $null; Detail = 'No time zone service responded.'
    }
    if (-not [bool](Get-RecoveryTimeConfigurationValue `
                -Configuration $Configuration `
                -Name NetworkTimeZoneLookupEnabled -Default $true)) {
        $result.State = 'Disabled'
        $result.Detail = 'Network time zone lookup is disabled by configuration.'
        return [pscustomobject]$result
    }
    $endpoints = @(Get-RecoveryTimeConfigurationValue `
            -Configuration $Configuration -Name NetworkTimeZoneEndpoints `
            -Default @())
    if ($endpoints.Count -eq 0) {
        $endpoints = @('https://ipwho.is/?fields=success,timezone',
            'https://ipinfo.io/timezone')
    }
    $timeout = [int](Get-RecoveryTimeConfigurationValue `
            -Configuration $Configuration `
            -Name NetworkTimeZoneLookupTimeoutMilliseconds -Default 3000)
    $failures = New-Object System.Collections.Generic.List[string]
    foreach ($endpoint in $endpoints) {
        $hostName = ([Uri][string]$endpoint).Host
        try {
            $text = [string](Invoke-RecoveryTimeZoneLookupRequest `
                    -Uri ([string]$endpoint) -TimeoutMilliseconds $timeout)
            $iana = $null
            if ($text.TrimStart().StartsWith('{')) {
                $json = $text | ConvertFrom-Json
                $ok = Get-RecoveryObjectPropertyValue $json 'success' $true
                $zone = Get-RecoveryObjectPropertyValue $json 'timezone' $null
                if ($ok -and $null -ne $zone) {
                    $iana = [string](Get-RecoveryObjectPropertyValue $zone 'id' '')
                }
            }
            else { $iana = $text.Trim() }
            if ([string]::IsNullOrWhiteSpace($iana) -or
                    $iana -notmatch '^[A-Za-z][A-Za-z0-9_+-]*(/[A-Za-z0-9_+-]+)*$') {
                $failures.Add("${hostName}: no usable time zone in the response")
                continue
            }
            $windowsId = ConvertTo-RecoveryWindowsTimeZoneId -IanaId $iana
            $result.IanaId = $iana
            $result.Source = $hostName
            if ($null -eq $windowsId) {
                $result.State = 'Unmapped'
                $result.Detail = "Network reported '$iana', which has no supported Windows time zone mapping."
                return [pscustomobject]$result
            }
            $result.State = 'Detected'
            $result.TimeZoneId = $windowsId
            $result.Detail = "Network location reported '$iana'."
            return [pscustomobject]$result
        }
        catch { $failures.Add("${hostName}: $($_.Exception.Message)") }
    }
    if ($failures.Count -gt 0) { $result.Detail = $failures -join '; ' }
    return [pscustomobject]$result
}

function Initialize-RecoveryTime {
    [CmdletBinding()]
    param (
        [AllowNull()][System.Collections.IDictionary]$Configuration,
        [string]$OfflineWindowsTimeZoneId,
        [switch]$SynchronizeFromNetwork,
        [switch]$Force
    )

    if ($null -ne $script:RecoveryTimeState -and -not $Force -and -not $SynchronizeFromNetwork) {
        return $script:RecoveryTimeState
    }
    $previousSource = if ($null -ne $script:RecoveryTimeState) {
        [string]$script:RecoveryTimeState.TimeSource
    }
    else { 'FirmwareOrRuntimeClock' }
    $pre = Get-RecoverySystemClockSnapshot
    $rtc = Get-RecoveryRuntimeRtcContext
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
        OriginalLocalTime = $null; OriginalUtcTime = $null
        ReferenceUtcTime = $null; Delta = $null
        CorrectionAttempted = $false; CorrectionSucceeded = $false
        CorrectedLocalTime = $null; CorrectedUtcTime = $null
        Provider = $null; Samples = @()
    }
    if (($syncEnabled -and $networkAvailable) -or $SynchronizeFromNetwork) {
        try {
            $syncParameters = @{
                # The boot profile explicitly authorizes correction of stale
                # firmware dates. Sample validation is still mandatory.
                ExplicitNetworkSynchronization = [bool]$SynchronizeFromNetwork -or
                    [bool](Get-RecoveryTimeConfigurationValue `
                        -Configuration $Configuration `
                        -Name AllowLargeAutomaticClockCorrection -Default $false)
                ValidationToleranceSeconds = [double](Get-RecoveryTimeConfigurationValue `
                    -Configuration $Configuration -Name ValidationToleranceSeconds -Default 5)
                MaximumCorrectionDays = [double](Get-RecoveryTimeConfigurationValue `
                    -Configuration $Configuration -Name MaximumAutomaticCorrectionDays -Default 7)
            }
            $servers = @(Get-RecoveryTimeConfigurationValue `
                -Configuration $Configuration -Name NetworkTimeServers -Default @())
            $timeout = [int](Get-RecoveryTimeConfigurationValue `
                -Configuration $Configuration -Name NetworkTimeTimeoutMilliseconds -Default 1500)
            $syncParameters.Server = $(if ($servers.Count) { $servers } else {
                @('time.cloudflare.com','time.google.com','time.windows.com')
            })
            $syncParameters.TimeoutMilliseconds = $timeout
            $syncAttempts = [Math]::Max(1, [Math]::Min(3, [int](
                Get-RecoveryTimeConfigurationValue -Configuration $Configuration `
                    -Name NetworkSynchronizationAttempts -Default 1)))
            if ($SynchronizeFromNetwork) { $syncAttempts = 1 }
            for ($syncAttempt = 0; $syncAttempt -lt $syncAttempts; $syncAttempt++) {
                $sync = Invoke-RecoveryTimeSynchronization @syncParameters
                if ($sync.Succeeded) { break }
                if ($syncAttempt + 1 -lt $syncAttempts) { Start-Sleep -Seconds 1 }
            }
        }
        catch {
            $sync = [pscustomobject][ordered]@{
                Attempted = $true; Succeeded = $false; Mechanism = $null
                Detail = $_.Exception.Message
            }
        }
    }

    $offlineContext = if ([string]::IsNullOrWhiteSpace(
            $OfflineWindowsTimeZoneId)) {
        Resolve-RecoveryOfflineWindowsTimeZoneContext
    }
    else {
        [pscustomobject][ordered]@{
            State = 'ProvidedByCaller'; TimeZoneId = $OfflineWindowsTimeZoneId
            WindowsRoot = $null; ExpectedUtcOffsetMinutes = $null
            DstState = 'Unknown'; Bias = $null; StandardBias = $null
            DaylightBias = $null; ActiveTimeBias = $null
            DynamicDaylightTimeDisabled = $null; RealTimeIsUniversal = $null
            RtcInterpretation = 'Unknown'
            Detail = 'Timezone context was supplied by the caller and was not applied.'
        }
    }
    $offlineState = [string]$offlineContext.State
    $zoneApplication = $null
    if ($offlineState -eq 'AssessmentFailed') {
        $warnings.Add("Offline Windows time context could not be assessed: $($offlineContext.Detail)")
    }
    if (-not [string]::IsNullOrWhiteSpace(
            [string]$offlineContext.TimeZoneId)) {
        if ([string]::Equals([string]$offlineContext.TimeZoneId,
                [string]$pre.TimeZoneId,
                [StringComparison]::OrdinalIgnoreCase)) {
            $offlineState = 'DetectedMatch'
        }
        else {
            $offlineState = 'DetectedMismatch'
        }
    }

    $timeZoneMismatch = $offlineState -eq 'DetectedMismatch'
    $networkZone = [pscustomobject][ordered]@{
        State = 'NotAttempted'; IanaId = $null; TimeZoneId = $null
        Source = $null
        Detail = 'Network time zone lookup was not needed or no network was available.'
    }
    $timeZoneSource = 'RuntimeDefault'
    $defaultTimeZoneId = [string](Get-RecoveryTimeConfigurationValue `
        -Configuration $Configuration -Name DefaultTimeZoneId -Default '')
    if (-not [string]::IsNullOrWhiteSpace($defaultTimeZoneId)) {
        # UTC synchronization and local display timezone are independent. One
        # unambiguous offline Windows zone corrects the configured default even
        # when network UTC is trusted; neither zone implies a clock adjustment.
        # Priority: one unambiguous offline Windows zone, then the zone the
        # network reports for this connection, then the configured default.
        $targetTimeZoneId = $defaultTimeZoneId
        $timeZoneSource = 'ConfiguredDefault'
        if ([string]$offlineContext.State -eq 'Detected' -and
                -not [string]::IsNullOrWhiteSpace([string]$offlineContext.TimeZoneId)) {
            $targetTimeZoneId = [string]$offlineContext.TimeZoneId
            $timeZoneSource = 'OfflineWindows'
        }
        elseif ($networkAvailable) {
            $networkZone = Resolve-RecoveryNetworkTimeZone -Configuration $Configuration
            if ([string]$networkZone.State -eq 'Detected') {
                $targetTimeZoneId = [string]$networkZone.TimeZoneId
                $timeZoneSource = 'NetworkLocation'
            }
        }
        try {
            if ($targetTimeZoneId -ine [string]$pre.TimeZoneId) {
                $zoneApplication = Set-RecoveryRuntimeTimeZone -TimeZoneId $targetTimeZoneId
            }
            if ([string]$offlineContext.State -eq 'Detected') { $offlineState = 'LocallyAuthoritative' }
        }
        catch { $warnings.Add("Runtime timezone '$targetTimeZoneId' could not be applied: $($_.Exception.Message)") }
    }
    # One unambiguous offline Windows installation may establish local display
    # context only when network time is unavailable. This never authorizes an
    # absolute clock correction or offset compensation.
    elseif (-not $sync.Succeeded -and [string]$offlineContext.State -eq 'Detected' -and
            -not [string]::IsNullOrWhiteSpace(
                [string]$offlineContext.TimeZoneId)) {
        try {
            $timeZoneSource = 'OfflineWindows'
            if ($offlineState -eq 'DetectedMismatch') {
                $zoneApplication = Set-RecoveryRuntimeTimeZone `
                    -TimeZoneId ([string]$offlineContext.TimeZoneId)
                $warnings.Add("Offline Windows timezone '$($offlineContext.TimeZoneId)' differed from runtime timezone '$($pre.TimeZoneId)' and was applied as locally authoritative display context; no absolute clock correction was made.")
            }
            $offlineState = 'LocallyAuthoritative'
        }
        catch {
            $warnings.Add("Offline Windows timezone '$($offlineContext.TimeZoneId)' could not be applied: $($_.Exception.Message)")
        }
    }
    elseif ($offlineState -eq 'DetectedMismatch') {
        $warnings.Add("Offline Windows timezone '$($offlineContext.TimeZoneId)' differs from runtime timezone '$($pre.TimeZoneId)'; network time authority took precedence and no timezone-derived clock correction was made.")
    }

    $post = Get-RecoverySystemClockSnapshot
    $plausible = $post.RuntimeUtcTime.Year -ge 2020 -and
        $post.RuntimeUtcTime.Year -le 2100
    $offlineAuthoritative = $offlineState -eq 'LocallyAuthoritative'
    $source = $(if ($sync.Succeeded) { 'NetworkTime' }
        elseif ($offlineAuthoritative) { 'OfflineWindows' }
        else { 'FirmwareOrRuntimeClock' })
    $confidence = $(if ($sync.Succeeded) { 'Trusted' }
        elseif ($offlineAuthoritative) { 'LocallyAuthoritative' }
        else { 'Unvalidated' })
    if (-not $sync.Succeeded) {
        $warnings.Add('System time could not be validated. Evidence timestamps may be inaccurate.')
    }
    if (-not $plausible) {
        $warnings.Add("The runtime clock is implausible: $($post.RuntimeUtcTime.ToString('o')).")
    }
    $networkReferenceUtc = Get-RecoveryObjectPropertyValue `
        $sync 'ReferenceUtcTime' $null
    $networkDelta = Get-RecoveryObjectPropertyValue $sync 'Delta' $null
    if ($null -eq $networkDelta -and [bool]$sync.Succeeded) {
        # Backward-compatible result for legacy providers and test doubles.
        $networkDelta = $post.RuntimeUtcTime - $pre.RuntimeUtcTime
    }
    $clockCorrectionAttempted = [bool](Get-RecoveryObjectPropertyValue `
        $sync 'CorrectionAttempted' ([bool]$sync.Succeeded))
    $clockCorrectionApplied = [bool](Get-RecoveryObjectPropertyValue `
        $sync 'CorrectionSucceeded' ([bool]$sync.Succeeded))

    $script:RecoveryTimeState = [pscustomobject][ordered]@{
        Initialized = $true
        InitialRuntimeLocalTime = Get-RecoverySnapshotOffsetText $pre
        InitialRuntimeUtcTime = $pre.RuntimeUtcTime
        InitialRuntimeTimeZoneId = $pre.TimeZoneId
        InitialRuntimeUtcOffsetMinutes = $pre.UtcOffsetMinutes
        InitialRuntimeDstState = $pre.DstState
        RuntimeLocalTime = $post.RuntimeLocalTime
        RuntimeUtcTime = $post.RuntimeUtcTime
        RuntimeDateTimeOffset = $post.RuntimeDateTimeOffset
        GetDateValue = $post.GetDateValue
        DateTimeUtcNow = $post.DateTimeUtcNow
        LocalTime = $post.RuntimeLocalTime
        UtcTime = $post.RuntimeUtcTime
        TimeZoneId = $post.TimeZoneId
        UtcOffsetMinutes = $post.UtcOffsetMinutes
        DstState = $post.DstState
        DaylightSavingActive = $post.DaylightSavingActive
        RtcInterpretation = $rtc.RtcInterpretation
        RtcInterpretationState = $rtc.RtcInterpretationState
        RealTimeIsUniversal = $rtc.RealTimeIsUniversal
        FirmwareClockValue = $rtc.FirmwareClockValue
        FirmwareClockState = $rtc.FirmwareClockState
        RtcDetail = $rtc.Detail
        TimeSource = $source
        TimeSourceConfidence = $confidence
        PreviousTimeSource = $(if ($sync.Succeeded) { $previousSource } else { $null })
        TimestampsTrusted = [bool]$sync.Succeeded
        SynchronizationAttempted = [bool]$sync.Attempted
        SynchronizationSucceeded = [bool]$sync.Succeeded
        SynchronizationMechanism = $sync.Mechanism
        SynchronizationDetail = $sync.Detail
        NetworkTimeProvider = Get-RecoveryObjectPropertyValue $sync 'Provider' $null
        NetworkOriginalLocalTime = Get-RecoveryObjectPropertyValue `
            $sync 'OriginalLocalTime' (Get-RecoverySnapshotOffsetText $pre)
        NetworkOriginalUtcTime = Get-RecoveryObjectPropertyValue `
            $sync 'OriginalUtcTime' $pre.RuntimeUtcTime
        NetworkReferenceUtcTime = $networkReferenceUtc
        NetworkTimeDelta = $networkDelta
        NetworkTimeSamples = @(Get-RecoveryObjectPropertyValue $sync 'Samples' @())
        NetworkCorrectedLocalTime = Get-RecoveryObjectPropertyValue `
            $sync 'CorrectedLocalTime' $null
        NetworkCorrectedUtcTime = Get-RecoveryObjectPropertyValue `
            $sync 'CorrectedUtcTime' $null
        NetworkAvailable = $networkAvailable
        OfflineWindowsTimeZoneState = $offlineState
        OfflineWindowsTimeZoneMismatch = $timeZoneMismatch
        OfflineWindowsTimeZoneId = $offlineContext.TimeZoneId
        OfflineWindowsRoot = $offlineContext.WindowsRoot
        OfflineWindowsExpectedUtcOffsetMinutes = Get-RecoveryObjectPropertyValue `
            $offlineContext 'ExpectedUtcOffsetMinutes' $null
        OfflineWindowsDstState = Get-RecoveryObjectPropertyValue `
            $offlineContext 'DstState' 'Unknown'
        OfflineWindowsBias = Get-RecoveryObjectPropertyValue $offlineContext 'Bias' $null
        OfflineWindowsStandardBias = Get-RecoveryObjectPropertyValue `
            $offlineContext 'StandardBias' $null
        OfflineWindowsDaylightBias = Get-RecoveryObjectPropertyValue `
            $offlineContext 'DaylightBias' $null
        OfflineWindowsActiveTimeBias = Get-RecoveryObjectPropertyValue `
            $offlineContext 'ActiveTimeBias' $null
        OfflineWindowsDynamicDaylightTimeDisabled = Get-RecoveryObjectPropertyValue `
            $offlineContext 'DynamicDaylightTimeDisabled' $null
        OfflineWindowsRealTimeIsUniversal = Get-RecoveryObjectPropertyValue `
            $offlineContext 'RealTimeIsUniversal' $null
        OfflineWindowsRtcInterpretation = Get-RecoveryObjectPropertyValue `
            $offlineContext 'RtcInterpretation' 'Unknown'
        OfflineWindowsTimeZoneDetail = $offlineContext.Detail
        TimeZoneSource = $timeZoneSource
        NetworkTimeZoneState = $networkZone.State
        NetworkTimeZoneIanaId = $networkZone.IanaId
        NetworkTimeZoneId = $networkZone.TimeZoneId
        NetworkTimeZoneSource = $networkZone.Source
        NetworkTimeZoneDetail = $networkZone.Detail
        TimeZoneContextApplied = $null -ne $zoneApplication
        TimeZoneApplicationMechanism = $(if ($null -ne $zoneApplication) {
                $zoneApplication.Mechanism
            } else { $null })
        RuntimeTimeZoneMatchesOfflineWindows = $(if ([string]::IsNullOrWhiteSpace(
                    [string]$offlineContext.TimeZoneId)) { $null } else {
                [string]::Equals([string]$post.TimeZoneId,
                    [string]$offlineContext.TimeZoneId,
                    [StringComparison]::OrdinalIgnoreCase)
            })
        TimeZoneContextUtcElapsed = $(if ($null -ne $zoneApplication) {
                $post.RuntimeUtcTime - $pre.RuntimeUtcTime
            } else { $null })
        PreCorrectionLocalTime = Get-RecoverySnapshotOffsetText $pre
        PreCorrectionDateTimeOffset = Get-RecoverySnapshotOffsetText $pre
        PreCorrectionUtcTime = $pre.RuntimeUtcTime
        PostCorrectionLocalTime = Get-RecoverySnapshotOffsetText $post
        PostCorrectionDateTimeOffset = Get-RecoverySnapshotOffsetText $post
        PostCorrectionUtcTime = $post.RuntimeUtcTime
        ClockCorrectionAttempted = $clockCorrectionAttempted
        ClockCorrectionApplied = $clockCorrectionApplied
        ClockCorrectionDelta = $networkDelta
        ClockCorrectionSource = $(if ($clockCorrectionApplied) { 'NetworkTime' } else { $null })
        ClockPlausible = $plausible
        Warnings = $warnings.ToArray()
    }
    return $script:RecoveryTimeState
}

function Set-RecoverySystemClockUtc {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][DateTime]$UtcTime)

    $setDate = Get-Command Set-Date -ErrorAction Stop
    $localTime = [TimeZoneInfo]::ConvertTimeFromUtc(
        [DateTime]::SpecifyKind($UtcTime, [DateTimeKind]::Utc),
        [TimeZoneInfo]::Local)
    & $setDate -Date $localTime -ErrorAction Stop | Out-Null
}

function New-RecoveryManualTimeCorrectionPlan {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][DateTimeOffset]$CorrectTime,
        [ValidateNotNullOrEmpty()][string]$Reason = 'Technician supplied time'
    )

    $snapshot = Get-RecoverySystemClockSnapshot
    $targetUtc = $CorrectTime.UtcDateTime
    return [pscustomobject][ordered]@{
        SchemaId = 'winpe-recovery.manual-time-plan'
        SchemaVersion = '1.0'
        OperationId = [Guid]::NewGuid()
        CreatedAtUtc = $snapshot.RuntimeUtcTime
        CurrentRuntimeLocalTime = $snapshot.RuntimeLocalTime
        CurrentRuntimeUtcTime = $snapshot.RuntimeUtcTime
        TargetDateTimeOffset = $CorrectTime
        TargetUtcTime = $targetUtc
        Reason = $Reason
        RequiredConfirmation = 'SET TIME {0}' -f $targetUtc.ToString(
            'yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture)
        IsMutating = $true
        ClockCorrectionSource = 'TechnicianSupplied'
    }
}

function Set-RecoveryManualTime {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$Plan,
        [Parameter(Mandatory)][AllowEmptyString()][string]$ConfirmationText
    )

    if ($Plan.SchemaId -ne 'winpe-recovery.manual-time-plan' -or
            $Plan.SchemaVersion -ne '1.0' -or -not [bool]$Plan.IsMutating) {
        throw 'Manual time correction requires a supported immutable plan.'
    }
    $operationId = [Guid]::Empty
    if (-not [Guid]::TryParse([string]$Plan.OperationId,
            [ref]$operationId) -or $operationId -eq [Guid]::Empty) {
        throw 'Manual time correction plan identity is invalid.'
    }
    if (-not $ConfirmationText.Equals([string]$Plan.RequiredConfirmation,
            [StringComparison]::Ordinal)) {
        throw 'Manual time correction confirmation does not exactly match the plan.'
    }
    $targetUtc = [DateTime]::SpecifyKind(
        [DateTime]$Plan.TargetUtcTime, [DateTimeKind]::Utc)
    $expectedConfirmation = 'SET TIME {0}' -f $targetUtc.ToString(
        'yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture)
    if (-not ([string]$Plan.RequiredConfirmation).Equals(
            $expectedConfirmation, [StringComparison]::Ordinal) -or
            -not $ConfirmationText.Equals(
                $expectedConfirmation, [StringComparison]::Ordinal)) {
        throw 'Manual time correction plan target or confirmation was modified.'
    }
    $targetOffset = [DateTimeOffset]$Plan.TargetDateTimeOffset
    if ($targetOffset.UtcDateTime -ne $targetUtc) {
        throw 'Manual time correction plan contains inconsistent target values.'
    }
    $pre = Get-RecoverySystemClockSnapshot
    Set-RecoverySystemClockUtc -UtcTime $targetUtc
    $post = Get-RecoverySystemClockSnapshot
    $script:RecoveryTimeState = $null
    $state = Initialize-RecoveryTime -Configuration @{
        Time = @{ NetworkSynchronizationEnabled = $false }
    } -Force
    $state.TimeSource = 'TechnicianSupplied'
    $state.TimeSourceConfidence = 'TechnicianConfirmed'
    $state.TimestampsTrusted = $true
    $state.Warnings = @($state.Warnings | Where-Object {
        $_ -ne 'System time could not be validated. Evidence timestamps may be inaccurate.'
    })
    $state.InitialRuntimeLocalTime = Get-RecoverySnapshotOffsetText $pre
    $state.InitialRuntimeUtcTime = $pre.RuntimeUtcTime
    $state.InitialRuntimeTimeZoneId = $pre.TimeZoneId
    $state.InitialRuntimeUtcOffsetMinutes = $pre.UtcOffsetMinutes
    $state.InitialRuntimeDstState = $pre.DstState
    $state.PreCorrectionLocalTime = Get-RecoverySnapshotOffsetText $pre
    $state.PreCorrectionDateTimeOffset = Get-RecoverySnapshotOffsetText $pre
    $state.PreCorrectionUtcTime = $pre.RuntimeUtcTime
    $state.PostCorrectionLocalTime = Get-RecoverySnapshotOffsetText $post
    $state.PostCorrectionDateTimeOffset = Get-RecoverySnapshotOffsetText $post
    $state.PostCorrectionUtcTime = $post.RuntimeUtcTime
    $state.ClockCorrectionAttempted = $true
    $state.ClockCorrectionApplied = $true
    $state.ClockCorrectionDelta = $post.RuntimeUtcTime - $pre.RuntimeUtcTime
    $state.ClockCorrectionSource = 'TechnicianSupplied'
    return $state
}

function Get-RecoveryTimeStatus {
    [CmdletBinding()]
    param()

    if ($null -eq $script:RecoveryTimeState) {
        return Initialize-RecoveryTime -Configuration $null
    }
    $snapshot = Get-RecoverySystemClockSnapshot
    foreach ($mapping in @{
            RuntimeLocalTime='RuntimeLocalTime'; RuntimeUtcTime='RuntimeUtcTime'
            RuntimeDateTimeOffset='RuntimeDateTimeOffset'; GetDateValue='GetDateValue'
            DateTimeUtcNow='DateTimeUtcNow'; LocalTime='RuntimeLocalTime'
            UtcTime='RuntimeUtcTime'; TimeZoneId='TimeZoneId'
            UtcOffsetMinutes='UtcOffsetMinutes'; DstState='DstState'
            DaylightSavingActive='DaylightSavingActive'
        }.GetEnumerator()) {
        $script:RecoveryTimeState.($mapping.Key) = $snapshot.($mapping.Value)
    }
    return $script:RecoveryTimeState
}

function Get-RecoveryUtcNow { [CmdletBinding()] param(); return [DateTime]::UtcNow }
function Get-RecoveryLocalNow { [CmdletBinding()] param(); return [DateTime]::Now }
function Get-RecoveryTimestamp {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Format)
    return (Get-RecoveryUtcNow).ToString(
        $Format, [Globalization.CultureInfo]::InvariantCulture)
}

Export-ModuleMember -Function @(
    'Get-RecoveryLocalNow'
    'Get-RecoveryTimestamp'
    'Get-RecoveryTimeStatus'
    'Get-RecoveryUtcNow'
    'Initialize-RecoveryTime'
    'New-RecoveryManualTimeCorrectionPlan'
    'Set-RecoveryManualTime'
    'Set-RecoveryRuntimeTimeZone'
)
