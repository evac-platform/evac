#Requires -Version 5.1

[CmdletBinding()]
param (
    [Parameter(Mandatory)][object]$PlatformContext,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$EvidenceDirectory,
    [string]$PlatformRoot = $PlatformContext.PlatformRoot,
    [string[]]$CommandName = @(
        'platform.status',
        'network.inventory',
        'diagnostics.inventory',
        'imaging.providers'
    )
)

$ErrorActionPreference = 'Stop'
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
    if ($name -like 'analytics.*' -or $name -eq 'platform.diagnostic-shell') {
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
                    })
            })
    }
}

$stamp = [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssfffZ')
$jsonPath = Join-Path $discovery.Evidence.Directory "recovery-analytics-$stamp.json"
$textPath = Join-Path $discovery.Evidence.Directory "recovery-analytics-$stamp.txt"
$result = [pscustomobject][ordered]@{
    SchemaId = 'winpe-recovery.analytics-dump'
    SchemaVersion = '1.0'
    CollectedAtUtc = [DateTime]::UtcNow.ToString('o')
    Discovery = $discovery
    CommandOutputs = $commandOutputs.ToArray()
    Evidence = [pscustomobject][ordered]@{
        Directory = $discovery.Evidence.Directory
        JsonPath = $jsonPath
        TextPath = $textPath
        DiscoveryJsonPath = $discovery.Evidence.JsonPath
        DiscoveryTextPath = $discovery.Evidence.TextPath
    }
}
$json = $result | ConvertTo-Json -Depth 40
[IO.File]::WriteAllText($jsonPath, $json, (New-Object Text.UTF8Encoding($false)))
[IO.File]::WriteAllText($textPath, $json, (New-Object Text.UTF8Encoding($false)))
$result
