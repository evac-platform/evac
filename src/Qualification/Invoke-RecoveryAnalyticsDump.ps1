#Requires -Version 5.1

[CmdletBinding()]
param (
    [Parameter(Mandatory)][object]$PlatformContext,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$EvidenceDirectory,
    [string]$PlatformRoot = $PlatformContext.PlatformRoot,
    [string[]]$CommandName = @(
        'platform.status',
        'network.inventory',
        'drivers.inventory',
        'diagnostics.inventory',
        'imaging.providers'
    )
)

$ErrorActionPreference = 'Stop'
$timeModule = Join-Path $PlatformRoot 'src\Core\Time\Recovery.Time.psd1'
Import-Module $timeModule -ErrorAction Stop

function ConvertTo-RecoveryAnalyticsException {
    param ([AllowNull()][System.Exception]$Exception)

    if ($null -eq $Exception) { return $null }
    return [pscustomobject][ordered]@{
        Type = $Exception.GetType().FullName
        Message = $Exception.Message
        StackTrace = $Exception.StackTrace
        InnerException = ConvertTo-RecoveryAnalyticsException `
            -Exception $Exception.InnerException
    }
}

function ConvertTo-RecoveryAnalyticsErrorRecord {
    param ([Parameter(Mandatory)][Management.Automation.ErrorRecord]$ErrorRecord)

    $invocation = $ErrorRecord.InvocationInfo
    return [pscustomobject][ordered]@{
        Exception = ConvertTo-RecoveryAnalyticsException $ErrorRecord.Exception
        FullyQualifiedErrorId = $ErrorRecord.FullyQualifiedErrorId
        CategoryInfo = [string]$ErrorRecord.CategoryInfo
        ScriptName = $(if ($null -eq $invocation) { $null } else { $invocation.ScriptName })
        LineNumber = $(if ($null -eq $invocation) { $null } else { $invocation.ScriptLineNumber })
        PositionMessage = $(if ($null -eq $invocation) { $null } else { $invocation.PositionMessage })
        ScriptStackTrace = $ErrorRecord.ScriptStackTrace
    }
}
$discoveryScript = Join-Path $PlatformRoot `
    'src\Qualification\Invoke-RecoveryDiscoveryQualification.ps1'
$catalog = @(Recovery.Commands\Get-RecoveryCommandCatalog)
$requestedNames = @($CommandName | Select-Object -Unique)

foreach ($name in $requestedNames) {
    $descriptor = @($catalog | Where-Object Name -eq $name)
    if ($descriptor.Count -ne 1) {
        throw "Unknown analytics command: $name"
    }
    if ($descriptor[0].IsMutating -or $descriptor[0].Phase -in @('Execution', 'Simulation')) {
        throw "Analytics command '$name' is not a read-only inventory, validation, verification, or tool command."
    }
    if (@($descriptor[0].RequiredParameters).Count -ne 0) {
        throw "Analytics command '$name' requires workflow parameters and cannot be collected automatically."
    }
    if ($name -like 'analytics.*' -or
            $name -in @('platform.diagnostic-shell', 'platform.command-shell', 'tools.browser')) {
        throw "Analytics command '$name' cannot be included in an analytics dump."
    }
}

$discovery = & $discoveryScript `
    -PlatformContext $PlatformContext `
    -PlatformRoot $PlatformRoot `
    -EvidenceDirectory $EvidenceDirectory
if ($null -eq $discovery.Evidence) {
    $messages = @($discovery.Errors | ForEach-Object { $_.Message }) -join '; '
    throw "Analytics destination validation failed. $messages"
}

$commandOutputs = New-Object System.Collections.Generic.List[object]
foreach ($name in $requestedNames) {
    try {
        $commandResult = Recovery.Commands\Invoke-RecoveryCommand `
            -Name $name `
            -Context $PlatformContext
        $commandOutputs.Add([pscustomobject][ordered]@{
                Name = $name
                Status = [string]$commandResult.Status
                Data = $commandResult.Data
                Errors = @($commandResult.Errors)
            })
    }
    catch {
        $commandOutputs.Add([pscustomobject][ordered]@{
                Name = $name
                Status = 'Failed'
                Data = $null
                Errors = @([pscustomobject][ordered]@{
                        Message = $_.Exception.Message
                        Diagnostics = ConvertTo-RecoveryAnalyticsErrorRecord $_
                    })
            })
    }
}

$stamp = Get-RecoveryTimestamp -Format 'yyyyMMddTHHmmssfffZ'
$jsonPath = Join-Path $discovery.Evidence.Directory "recovery-analytics-$stamp.json"
$textPath = Join-Path $discovery.Evidence.Directory "recovery-analytics-$stamp.txt"
$result = [pscustomobject][ordered]@{
    SchemaId = 'winpe-recovery.analytics-dump'
    SchemaVersion = '1.0'
    CollectedAtUtc = (Get-RecoveryUtcNow).ToString('o')
    Time = Get-RecoveryTimeStatus
    Discovery = $discovery
    CaptureHistory = @(if ($null -ne $PlatformContext.PSObject.Properties[
                'CaptureHistory']) {
            @($PlatformContext.CaptureHistory | Select-Object -Last 10)
        })
    RestoreHistory = @(if ($null -ne $PlatformContext.PSObject.Properties['RestoreHistory']) { @($PlatformContext.RestoreHistory | Select-Object -Last 10) })
    DriverRecoveryHistory = @(if ($null -ne $PlatformContext.PSObject.Properties[
                'DriverRecoveryHistory']) {
            @($PlatformContext.DriverRecoveryHistory)
        })
    CommandOutputs = $commandOutputs.ToArray()
    Evidence = [pscustomobject][ordered]@{
        Directory = $discovery.Evidence.Directory
        JsonPath = $jsonPath
        TextPath = $textPath
        DiscoveryJsonPath = $discovery.Evidence.JsonPath
        DiscoveryTextPath = $discovery.Evidence.TextPath
    }
}
Import-Module (Join-Path $PSScriptRoot 'Recovery.AnalyticsSerialization.psm1') -ErrorAction Stop
$compact = Compress-RecoveryAnalyticsEvidence -Evidence $result
$json = $compact | ConvertTo-Json -Depth 80 -Compress
[IO.File]::WriteAllText($jsonPath, $json, (New-Object Text.UTF8Encoding($false)))
$readable = $compact | ConvertTo-Json -Depth 80
[IO.File]::WriteAllText($textPath, $readable, (New-Object Text.UTF8Encoding($false)))
$result
