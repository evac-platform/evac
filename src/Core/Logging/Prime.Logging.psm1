#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$timeModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Time/Prime.Time.psd1'
Import-Module $timeModule -ErrorAction Stop

$script:LoggingState = [ordered]@{
    Enabled      = $false
    Initialized  = $false
    LogPath      = $null
    StructuredLogPath = $null
    MinimumLevel = 'Information'
}

$script:LogLevelRank = @{
    Debug       = 0
    Information = 1
    Warning     = 2
    Error       = 3
}


function Protect-PrimeLogMessage {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Message
    )

    $protectedMessage = [regex]::Replace(
        $Message,
        '\b(?:\d{6}-){7}\d{6}\b',
        '[REDACTED RECOVERY KEY]'
    )
    $protectedMessage = [regex]::Replace(
        $protectedMessage,
        '(?i)(\bauthorization\b\s*[:=]\s*)(?:basic|bearer)\s+[^\s,;]+',
        '$1[REDACTED]'
    )
    $protectedMessage = [regex]::Replace(
        $protectedMessage,
        '(?i)\b(password|passwd|passphrase|token|secret|api[_-]?key|recovery[_-]?key)\b\s*[:=]\s*(?:"[^"]*"|''[^'']*''|[^\s,;]+)',
        '$1=[REDACTED]'
    )

    return $protectedMessage
}


function Test-PrimeLogDirectoryWritable {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Path
    )

    $probe = $null
    $probePath = $null

    try {
        if (-not [System.IO.Directory]::Exists($Path)) {
            [void] [System.IO.Directory]::CreateDirectory($Path)
        }

        $probePath = Join-Path $Path ([System.IO.Path]::GetRandomFileName())
        $probe = [System.IO.File]::Open(
            $probePath,
            [System.IO.FileMode]::CreateNew,
            [System.IO.FileAccess]::Write,
            [System.IO.FileShare]::None
        )
        $probe.Dispose()
        [System.IO.File]::Delete($probePath)

        return $true
    }
    catch {
        if ($probe) {
            try {
                $probe.Dispose()
            }
            catch {
                # The probe is best-effort and must not mask path fallback.
            }
        }

        if ($probePath -and [System.IO.File]::Exists($probePath)) {
            try {
                [System.IO.File]::Delete($probePath)
            }
            catch {
                # Continue to the next candidate if probe cleanup also fails.
            }
        }

        return $false
    }
}


function Resolve-PrimeLogTarget {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$PlatformRoot,

        [AllowNull()]
        [string]$ConfiguredPath
    )

    $timestamp = Get-PrimeTimestamp -Format 'yyyyMMdd-HHmmss'
    $defaultFileName = 'Evac-{0}-{1}.log' -f $timestamp, $PID
    $targets = New-Object System.Collections.Generic.List[object]

    if (-not [string]::IsNullOrWhiteSpace($ConfiguredPath)) {
        $expandedPath = [Environment]::ExpandEnvironmentVariables($ConfiguredPath)
        if (-not [System.IO.Path]::IsPathRooted($expandedPath)) {
            $expandedPath = Join-Path $PlatformRoot $expandedPath
        }

        $expandedPath = [System.IO.Path]::GetFullPath($expandedPath)
        if ([System.IO.Path]::GetExtension($expandedPath) -ieq '.log') {
            $targets.Add([pscustomobject]@{
                    Directory = [System.IO.Path]::GetDirectoryName($expandedPath)
                    FilePath = $expandedPath
                })
        }
        else {
            $targets.Add([pscustomobject]@{
                    Directory = $expandedPath
                    FilePath = (Join-Path $expandedPath $defaultFileName)
                })
        }
    }

    $platformLogDirectory = Join-Path $PlatformRoot 'logs'
    $targets.Add([pscustomobject]@{
            Directory = $platformLogDirectory
            FilePath = (Join-Path $platformLogDirectory $defaultFileName)
        })

    if (-not [string]::IsNullOrWhiteSpace($env:TEMP)) {
        $tempLogDirectory = Join-Path `
            (Join-Path $env:TEMP 'EVAC') `
            'logs'
        $targets.Add([pscustomobject]@{
                Directory = $tempLogDirectory
                FilePath = (Join-Path $tempLogDirectory $defaultFileName)
            })
    }

    $systemTempLogDirectory = Join-Path `
        (Join-Path `
            ([System.IO.Path]::GetTempPath()) `
            'EVAC') `
        'logs'
    $targets.Add([pscustomobject]@{
            Directory = $systemTempLogDirectory
            FilePath = (Join-Path $systemTempLogDirectory $defaultFileName)
        })

    foreach ($target in $targets) {
        if (Test-PrimeLogDirectoryWritable -Path $target.Directory) {
            return $target.FilePath
        }
    }

    throw 'No writable recovery log location could be found.'
}


function Initialize-PrimeLogging {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$PlatformRoot,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Configuration
    )

    $PlatformRoot = [System.IO.Path]::GetFullPath($PlatformRoot)
    $loggingConfiguration = $null

    if ($Configuration.Contains('Logging')) {
        $loggingConfiguration = $Configuration['Logging']
    }

    $enabled = $true
    $minimumLevel = 'Information'
    $configuredPath = $null

    if ($loggingConfiguration -is [System.Collections.IDictionary]) {
        if ($loggingConfiguration.Contains('Enabled')) {
            $enabled = [bool]$loggingConfiguration['Enabled']
        }

        if ($loggingConfiguration.Contains('MinimumLevel')) {
            $minimumLevel = [string]$loggingConfiguration['MinimumLevel']
        }

        if ($loggingConfiguration.Contains('Path')) {
            $configuredPath = [string]$loggingConfiguration['Path']
        }
    }

    if (-not $script:LogLevelRank.ContainsKey($minimumLevel)) {
        throw "Unsupported recovery log minimum level '$minimumLevel'."
    }

    $script:LoggingState.Enabled = $enabled
    $script:LoggingState.Initialized = $true
    $script:LoggingState.MinimumLevel = $minimumLevel
    $script:LoggingState.LogPath = $null
    $script:LoggingState.StructuredLogPath = $null

    if ($enabled) {
        $script:LoggingState.LogPath = Resolve-PrimeLogTarget `
            -PlatformRoot $PlatformRoot `
            -ConfiguredPath $configuredPath
        $script:LoggingState.StructuredLogPath = `
            [System.IO.Path]::ChangeExtension(
                $script:LoggingState.LogPath,
                '.jsonl'
            )
    }

    return [pscustomobject]@{
        Enabled      = $script:LoggingState.Enabled
        LogPath      = $script:LoggingState.LogPath
        StructuredLogPath = $script:LoggingState.StructuredLogPath
        MinimumLevel = $script:LoggingState.MinimumLevel
    }
}


function Write-PrimeLog {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateSet('Information', 'Warning', 'Error', 'Debug')]
        [string]$Level,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Message,

        [ValidatePattern('^[A-Za-z0-9._-]+$')]
        [string]$Component = 'Platform',

        [Nullable[Guid]]$OperationId,

        [switch]$NoConsole
    )

    if (-not $script:LoggingState.Initialized) {
        throw 'EVAC logging has not been initialized.'
    }

    if (-not $script:LoggingState.Enabled) {
        return
    }

    if ($script:LogLevelRank[$Level] -lt `
            $script:LogLevelRank[$script:LoggingState.MinimumLevel]) {
        return
    }

    $safeMessage = Protect-PrimeLogMessage -Message $Message

    # Keep each event on one line so embedded newlines cannot forge log entries.
    $safeMessage = $safeMessage.Replace("`r", '\r').Replace("`n", '\n')
    $timestamp = Get-PrimeTimestamp `
        -Format 'yyyy-MM-ddTHH:mm:ss.fffZ'
    $line = '[{0}] [{1}] {2}' -f $timestamp, $Level.ToUpperInvariant(), $safeMessage
    $event = [ordered]@{
        SchemaId = 'evac.log-event'
        SchemaVersion = '1.0'
        TimestampUtc = $timestamp
        Level = $Level
        Component = $Component
        OperationId = $(if ($null -eq $OperationId) {
                $null
            }
            else {
                [string]$OperationId
            })
        Message = $safeMessage
        ProcessId = $PID
    }

    if (-not $NoConsole -or $Level -in @('Warning', 'Error')) {
        switch ($Level) {
            'Warning' { Write-Host $line -ForegroundColor Yellow }
            'Error' { Write-Host $line -ForegroundColor Red }
            'Debug' { Write-Host $line -ForegroundColor DarkGray }
            default { Write-Host $line }
        }
    }

    try {
        $encoding = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::AppendAllText(
            $script:LoggingState.LogPath,
            $line + [Environment]::NewLine,
            $encoding
        )
        [System.IO.File]::AppendAllText(
            $script:LoggingState.StructuredLogPath,
            (($event | ConvertTo-Json -Compress) + [Environment]::NewLine),
            $encoding
        )
    }
    catch {
        Write-Warning "Unable to write to the recovery log: $($_.Exception.Message)"
    }
}


Export-ModuleMember -Function @(
    'Initialize-PrimeLogging'
    'Write-PrimeLog'
)
