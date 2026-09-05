#Requires -Version 5.1

[CmdletBinding()]
param (
    [AllowNull()][object]$PlatformContext = $global:PlatformContext,

    [string]$PlatformRoot,

    [string]$EvidenceDirectory
)

$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($PlatformRoot)) {
    if ($null -ne $PlatformContext -and
            $null -ne $PlatformContext.PSObject.Properties['PlatformRoot']) {
        $PlatformRoot = [string]$PlatformContext.PlatformRoot
    }
    else {
        $PlatformRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    }
}
$PlatformRoot = [IO.Path]::GetFullPath($PlatformRoot)

function New-RecoveryDiscoveryError {
    param ([string]$Phase, [string]$Message)

    [pscustomobject][ordered]@{
        Phase = $Phase
        Message = $Message
    }
}

function Test-RecoveryDiscoverySessionIdentity {
    param ([AllowNull()][object]$Context)

    if ($null -eq $Context) { return $false }
    $version = $Context.PSObject.Properties['ContextVersion']
    $session = $Context.PSObject.Properties['SessionId']
    $parsed = [Guid]::Empty
    return $null -ne $version -and [string]$version.Value -eq '1.0' -and
        $null -ne $session -and
        [Guid]::TryParse([string]$session.Value, [ref]$parsed) -and
        $parsed -ne [Guid]::Empty
}

function Resolve-RecoveryExternalEvidenceDirectory {
    param (
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][object]$Inventory
    )

    $resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    if ($resolved.StartsWith('\\')) {
        return $resolved
    }

    $requestedRoot = [IO.Path]::GetPathRoot($resolved)
    $partitions = @($Inventory.Partitions | Where-Object {
            foreach ($accessPath in @($_.AccessPaths)) {
                if ([string]::Equals(
                        [IO.Path]::GetPathRoot([string]$accessPath),
                        $requestedRoot,
                        [StringComparison]::OrdinalIgnoreCase)) {
                    return $true
                }
            }
            return $false
        })
    if ($partitions.Count -ne 1) {
        throw "Evidence path '$Path' does not map to exactly one discovered partition."
    }
    $disks = @($Inventory.Disks | Where-Object {
            $_.DiskNumber -eq $partitions[0].DiskNumber
        })
    if ($disks.Count -ne 1 -or
            [string]::IsNullOrWhiteSpace([string]$disks[0].StableId)) {
        throw "Evidence path '$Path' does not map to one disk with a stable identity."
    }
    if ([string]$disks[0].BusType -notin @('USB', 'SD', 'MMC')) {
        throw "Evidence path '$Path' is not on a discovered external USB, SD, or MMC disk."
    }
    return $resolved
}

$errors = New-Object System.Collections.Generic.List[object]
$runtimeQualification = $null
$preflight = $null
$inventoryResult = $null
$inventory = $null
$windowsInstallations = @()
$sessionReady = Test-RecoveryDiscoverySessionIdentity -Context $PlatformContext
if (-not $sessionReady) {
    $errors.Add((New-RecoveryDiscoveryError `
                -Phase 'Session' `
                -Message 'A supported PlatformContext with a non-empty session identity is required for command discovery.'))
}

try {
    $qualificationScript = Join-Path $PlatformRoot `
        'src\Qualification\Test-RecoveryPlatform.ps1'
    $runtimeQualification = & $qualificationScript `
        -PlatformRoot $PlatformRoot `
        -NoThrow
}
catch {
    $errors.Add((New-RecoveryDiscoveryError `
                -Phase 'RuntimeQualification' `
                -Message $_.Exception.Message))
}

if ($sessionReady) {
    try {
        $preflight = Recovery.Commands\Invoke-RecoveryCommand `
            -Name 'platform.preflight' `
            -Context $PlatformContext
    }
    catch {
        $errors.Add((New-RecoveryDiscoveryError `
                    -Phase 'Preflight' `
                    -Message $_.Exception.Message))
    }

    try {
        $inventoryResult = Recovery.Commands\Invoke-RecoveryCommand `
            -Name 'storage.inventory' `
            -Context $PlatformContext
        if ($inventoryResult.Status -ne 'Succeeded') {
            throw "storage.inventory returned status '$($inventoryResult.Status)'."
        }
        $inventory = $inventoryResult.Data
    }
    catch {
        $errors.Add((New-RecoveryDiscoveryError `
                    -Phase 'StorageInventory' `
                    -Message $_.Exception.Message))
    }
}

if ($null -ne $inventory) {
    try {
        $storageModule = Join-Path $PlatformRoot 'src\Storage\Recovery.Storage.psd1'
        Import-Module $storageModule -ErrorAction Stop
        $windowsInstallations = @(
            Recovery.Storage\Get-RecoveryWindowsInstallation `
                -Inventory $inventory
        )
    }
    catch {
        $errors.Add((New-RecoveryDiscoveryError `
                    -Phase 'WindowsDiscovery' `
                    -Message $_.Exception.Message))
    }
}

$qualificationPassed = $null -ne $runtimeQualification -and
    [bool]$runtimeQualification.Passed
$preflightPassed = $null -ne $preflight -and $preflight.Status -eq 'Succeeded'
$discoveryPassed = $null -ne $inventory -and
    @($errors | Where-Object Phase -in @('StorageInventory', 'WindowsDiscovery')).Count -eq 0
$result = [pscustomobject][ordered]@{
    SchemaId = 'winpe-recovery.discovery-qualification'
    SchemaVersion = '1.0'
    CollectedAtUtc = [DateTime]::UtcNow.ToString('o')
    PlatformRoot = $PlatformRoot
    SessionReady = $sessionReady
    QualificationPassed = $qualificationPassed
    PreflightPassed = $preflightPassed
    DiscoveryPassed = $discoveryPassed
    Passed = $sessionReady -and $qualificationPassed -and
        $preflightPassed -and $discoveryPassed
    RuntimeIdentity = if ($sessionReady) { $PlatformContext.RuntimeIdentity } else { $null }
    RuntimeQualification = $runtimeQualification
    Preflight = $preflight
    StorageInventory = $inventory
    WindowsInstallations = $windowsInstallations
    Errors = $errors.ToArray()
    Evidence = $null
}

if (-not [string]::IsNullOrWhiteSpace($EvidenceDirectory)) {
    try {
        if ($null -eq $inventory) {
            throw 'External evidence destination cannot be validated because storage discovery did not succeed.'
        }
        $directory = Resolve-RecoveryExternalEvidenceDirectory `
            -Path $EvidenceDirectory `
            -Inventory $inventory
        [void][IO.Directory]::CreateDirectory($directory)
        $stamp = [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssZ')
        $jsonPath = Join-Path $directory "discovery-qualification-$stamp.json"
        $textPath = Join-Path $directory "discovery-qualification-$stamp.txt"
        $result.Evidence = [pscustomobject][ordered]@{
            Directory = $directory
            JsonPath = $jsonPath
            TextPath = $textPath
        }
        $json = $result | ConvertTo-Json -Depth 30
        [IO.File]::WriteAllText(
            $jsonPath,
            $json,
            (New-Object Text.UTF8Encoding($false))
        )
        $text = @(
            'WinPE Recovery Discovery Qualification'
            "CollectedAtUtc: $($result.CollectedAtUtc)"
            "SessionReady: $($result.SessionReady)"
            "QualificationPassed: $($result.QualificationPassed)"
            "PreflightPassed: $($result.PreflightPassed)"
            "DiscoveryPassed: $($result.DiscoveryPassed)"
            ''
            $json
        ) -join [Environment]::NewLine
        [IO.File]::WriteAllText(
            $textPath,
            $text,
            (New-Object Text.UTF8Encoding($false))
        )
    }
    catch {
        $result.Evidence = $null
        $errors.Add((New-RecoveryDiscoveryError `
                    -Phase 'Evidence' `
                    -Message $_.Exception.Message))
        $result.Errors = $errors.ToArray()
    }
}

$result
