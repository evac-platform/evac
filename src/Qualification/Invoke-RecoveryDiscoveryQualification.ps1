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
$timeModule = Join-Path $PlatformRoot 'src\Core\Time\Recovery.Time.psd1'
Import-Module $timeModule -ErrorAction Stop
$collectorTimer = [Diagnostics.Stopwatch]::StartNew()

function Write-RecoveryDiscoveryStep {
    param ([int]$Step, [int]$Total, [string]$Message)

    Write-Host ('[STEP {0}/{1}] [{2:N2}s] {3}' -f `
            $Step, $Total, $collectorTimer.Elapsed.TotalSeconds, $Message)
}

function Get-RecoveryDiscoveryProperty {
    param ([AllowNull()][object]$InputObject, [string]$Name)

    if ($null -eq $InputObject) { return $null }
    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return $property.Value
}

function ConvertTo-RecoveryDiscoveryStringArray {
    param ([AllowNull()][object]$Value)
    if ($null -eq $Value) { return @() }
    return @($Value | ForEach-Object { [string]$_ } | Where-Object {
            -not [string]::IsNullOrWhiteSpace($_)
        })
}

function ConvertTo-RecoveryDiscoveryRuntimeIdentity {
    param ([object]$Context, [string]$ResolvedPlatformRoot)

    $identity = Get-RecoveryDiscoveryProperty $Context 'RuntimeIdentity'
    $environment = Get-RecoveryDiscoveryProperty $Context 'Environment'
    $profile = Get-RecoveryDiscoveryProperty $identity 'BuildProfile'
    return [pscustomobject][ordered]@{
        ContextVersion = Get-RecoveryDiscoveryProperty $Context 'ContextVersion'
        SessionId = [string](Get-RecoveryDiscoveryProperty $Context 'SessionId')
        PlatformRoot = $ResolvedPlatformRoot
        Platform = Get-RecoveryDiscoveryProperty $environment 'Platform'
        IsWinPE = Get-RecoveryDiscoveryProperty $environment 'IsWinPE'
        PowerShellVersion = Get-RecoveryDiscoveryProperty $environment 'PowerShellVersion'
        ProcessArchitecture = Get-RecoveryDiscoveryProperty $environment 'ProcessArchitecture'
        BuildIdentity = if ($null -eq $identity) { $null } else {
            [pscustomobject][ordered]@{
                SchemaId = Get-RecoveryDiscoveryProperty $identity 'SchemaId'
                SchemaVersion = Get-RecoveryDiscoveryProperty $identity 'SchemaVersion'
                PlatformVersion = Get-RecoveryDiscoveryProperty $identity 'PlatformVersion'
                GitCommit = Get-RecoveryDiscoveryProperty $identity 'GitCommit'
                SourceTreeDirty = Get-RecoveryDiscoveryProperty $identity 'SourceTreeDirty'
                SourceTreeStatus = Get-RecoveryDiscoveryProperty $identity 'SourceTreeStatus'
                BuildTimestampUtc = Get-RecoveryDiscoveryProperty $identity 'BuildTimestampUtc'
                Architecture = Get-RecoveryDiscoveryProperty $identity 'Architecture'
                AdkVersion = Get-RecoveryDiscoveryProperty $identity 'AdkVersion'
                WinPEVersion = Get-RecoveryDiscoveryProperty $identity 'WinPEVersion'
                Language = Get-RecoveryDiscoveryProperty $identity 'Language'
                ProfileId = Get-RecoveryDiscoveryProperty $profile 'Id'
                ProfileVersion = Get-RecoveryDiscoveryProperty $profile 'Version'
            }
        }
    }
}

function ConvertTo-RecoveryDiscoveryInventory {
    param ([AllowNull()][object]$Inventory)

    if ($null -eq $Inventory) { return $null }
    $disks = @((Get-RecoveryDiscoveryProperty $Inventory 'Disks') | ForEach-Object {
            [pscustomobject][ordered]@{
                DiskNumber = Get-RecoveryDiscoveryProperty $_ 'DiskNumber'
                StableId = Get-RecoveryDiscoveryProperty $_ 'StableId'
                IdentityKind = Get-RecoveryDiscoveryProperty $_ 'IdentityKind'
                FriendlyName = Get-RecoveryDiscoveryProperty $_ 'FriendlyName'
                Manufacturer = Get-RecoveryDiscoveryProperty $_ 'Manufacturer'
                Model = Get-RecoveryDiscoveryProperty $_ 'Model'
                SerialNumber = Get-RecoveryDiscoveryProperty $_ 'SerialNumber'
                UniqueId = Get-RecoveryDiscoveryProperty $_ 'UniqueId'
                Guid = Get-RecoveryDiscoveryProperty $_ 'Guid'
                SizeBytes = Get-RecoveryDiscoveryProperty $_ 'SizeBytes'
                BusType = Get-RecoveryDiscoveryProperty $_ 'BusType'
                PartitionStyle = Get-RecoveryDiscoveryProperty $_ 'PartitionStyle'
                OperationalStatus = ConvertTo-RecoveryDiscoveryStringArray `
                    (Get-RecoveryDiscoveryProperty $_ 'OperationalStatus')
                HealthStatus = Get-RecoveryDiscoveryProperty $_ 'HealthStatus'
                IsBoot = Get-RecoveryDiscoveryProperty $_ 'IsBoot'
                IsSystem = Get-RecoveryDiscoveryProperty $_ 'IsSystem'
                IsOffline = Get-RecoveryDiscoveryProperty $_ 'IsOffline'
                IsReadOnly = Get-RecoveryDiscoveryProperty $_ 'IsReadOnly'
                IsInternal = Get-RecoveryDiscoveryProperty $_ 'IsInternal'
                IsExternal = Get-RecoveryDiscoveryProperty $_ 'IsExternal'
                IsRemovable = Get-RecoveryDiscoveryProperty $_ 'IsRemovable'
                AddressableForMutation = Get-RecoveryDiscoveryProperty `
                    $_ 'AddressableForMutation'
                ProtectedReasons = ConvertTo-RecoveryDiscoveryStringArray `
                    (Get-RecoveryDiscoveryProperty $_ 'ProtectedReasons')
                IsEligibleForGuardedMutation = Get-RecoveryDiscoveryProperty $_ 'IsEligibleForGuardedMutation'
                SafetyFlags = ConvertTo-RecoveryDiscoveryStringArray `
                    (Get-RecoveryDiscoveryProperty $_ 'SafetyFlags')
                Location = Get-RecoveryDiscoveryProperty $_ 'Location'
                DevicePath = Get-RecoveryDiscoveryProperty $_ 'DevicePath'
            }
        })
    $partitions = @((Get-RecoveryDiscoveryProperty $Inventory 'Partitions') | ForEach-Object {
            [pscustomobject][ordered]@{
                DiskNumber = Get-RecoveryDiscoveryProperty $_ 'DiskNumber'
                PartitionNumber = Get-RecoveryDiscoveryProperty $_ 'PartitionNumber'
                StableId = Get-RecoveryDiscoveryProperty $_ 'StableId'
                ParentDiskStableId = Get-RecoveryDiscoveryProperty $_ 'ParentDiskStableId'
                IdentityKind = Get-RecoveryDiscoveryProperty $_ 'IdentityKind'
                IdentityIsNative = Get-RecoveryDiscoveryProperty $_ 'IdentityIsNative'
                Guid = Get-RecoveryDiscoveryProperty $_ 'Guid'
                Type = Get-RecoveryDiscoveryProperty $_ 'Type'
                GptType = Get-RecoveryDiscoveryProperty $_ 'GptType'
                MbrType = Get-RecoveryDiscoveryProperty $_ 'MbrType'
                PartitionRole = Get-RecoveryDiscoveryProperty $_ 'PartitionRole'
                SizeBytes = Get-RecoveryDiscoveryProperty $_ 'SizeBytes'
                OffsetBytes = Get-RecoveryDiscoveryProperty $_ 'OffsetBytes'
                DriveLetter = Get-RecoveryDiscoveryProperty $_ 'DriveLetter'
                AccessPaths = ConvertTo-RecoveryDiscoveryStringArray `
                    (Get-RecoveryDiscoveryProperty $_ 'AccessPaths')
                FileSystem = Get-RecoveryDiscoveryProperty $_ 'FileSystem'
                FileSystemLabel = Get-RecoveryDiscoveryProperty $_ 'FileSystemLabel'
                SizeRemainingBytes = Get-RecoveryDiscoveryProperty $_ 'SizeRemainingBytes'
                VolumePath = Get-RecoveryDiscoveryProperty $_ 'VolumePath'
                VolumeHealthStatus = Get-RecoveryDiscoveryProperty $_ 'VolumeHealthStatus'
                VolumeOperationalStatus = ConvertTo-RecoveryDiscoveryStringArray `
                    (Get-RecoveryDiscoveryProperty $_ 'VolumeOperationalStatus')
                VolumeSemanticState = Get-RecoveryDiscoveryProperty `
                    $_ 'VolumeSemanticState'
                BitLockerAssessment = Get-RecoveryDiscoveryProperty `
                    $_ 'BitLockerAssessment'
                IsActive = Get-RecoveryDiscoveryProperty $_ 'IsActive'
                IsBoot = Get-RecoveryDiscoveryProperty $_ 'IsBoot'
                IsSystem = Get-RecoveryDiscoveryProperty $_ 'IsSystem'
                IsHidden = Get-RecoveryDiscoveryProperty $_ 'IsHidden'
                IsOffline = Get-RecoveryDiscoveryProperty $_ 'IsOffline'
                IsReadOnly = Get-RecoveryDiscoveryProperty $_ 'IsReadOnly'
                NoDefaultDriveLetter = Get-RecoveryDiscoveryProperty $_ 'NoDefaultDriveLetter'
                AddressableForMutation = Get-RecoveryDiscoveryProperty `
                    $_ 'AddressableForMutation'
                ProtectedReasons = ConvertTo-RecoveryDiscoveryStringArray `
                    (Get-RecoveryDiscoveryProperty $_ 'ProtectedReasons')
                IsEligibleForGuardedMutation = Get-RecoveryDiscoveryProperty $_ 'IsEligibleForGuardedMutation'
                SafetyFlags = ConvertTo-RecoveryDiscoveryStringArray `
                    (Get-RecoveryDiscoveryProperty $_ 'SafetyFlags')
            }
        })
    return [pscustomobject][ordered]@{
        DetectedAtUtc = Get-RecoveryDiscoveryProperty $Inventory 'DetectedAtUtc'
        StorageCmdletsAvailable = Get-RecoveryDiscoveryProperty $Inventory 'StorageCmdletsAvailable'
        Disks = $disks
        Partitions = $partitions
    }
}

function ConvertTo-RecoveryDiscoveryWindowsInstallations {
    param ([object[]]$Installations)

    return @($Installations | ForEach-Object {
            $hasSoftware = [bool](Get-RecoveryDiscoveryProperty $_ 'HasSoftwareHive')
            $windowsPath = Get-RecoveryDiscoveryProperty $_ 'WindowsPath'
            $assessment = Get-RecoveryDiscoveryProperty $_ 'BitLockerAssessment'
            if ($null -eq $assessment) {
                $assessment = Recovery.Storage\Get-RecoveryBitLockerAssessment `
                    -MountPoint ([string](Get-RecoveryDiscoveryProperty $_ 'RootPath'))
            }
            $assessmentStatus = [string](Get-RecoveryDiscoveryProperty $assessment 'Status')
            $assessmentError = Get-RecoveryDiscoveryProperty $assessment 'Error'
            $isAccessible = Get-RecoveryDiscoveryProperty $_ 'IsAccessible'
            if ($null -eq $isAccessible) { $isAccessible = $true }
            [pscustomobject][ordered]@{
                RootPath = Get-RecoveryDiscoveryProperty $_ 'RootPath'
                WindowsPath = $windowsPath
                DiskNumber = Get-RecoveryDiscoveryProperty $_ 'DiskNumber'
                PartitionNumber = Get-RecoveryDiscoveryProperty $_ 'PartitionNumber'
                DiskStableId = Get-RecoveryDiscoveryProperty $_ 'DiskStableId'
                PartitionStableId = Get-RecoveryDiscoveryProperty $_ 'PartitionStableId'
                SystemHivePath = Get-RecoveryDiscoveryProperty $_ 'SystemHivePath'
                SoftwareHivePath = if ($hasSoftware -and $windowsPath) {
                    Join-Path $windowsPath 'System32\Config\SOFTWARE'
                } else { $null }
                HasSoftwareHive = $hasSoftware
                WindowsPresence = Get-RecoveryDiscoveryProperty $_ 'WindowsPresence'
                IsAccessible = [bool]$isAccessible
                AccessStatus = $(if ($assessmentStatus -eq 'EncryptedLocked') {
                        'EncryptedLocked'
                    }
                    elseif ($isAccessible) { 'Accessible' }
                    else { 'Inaccessible' })
                BitLockerStatus = $assessmentStatus
                BitLockerAssessment = $assessment
                QualificationErrors = $(if ($assessmentStatus -eq 'AssessmentFailed') {
                        @([string](Get-RecoveryDiscoveryProperty $assessmentError 'Message'))
                    }
                    else { @() })
            }
        })
}

function ConvertTo-RecoveryDiscoveryException {
    param ([AllowNull()][System.Exception]$Exception)

    if ($null -eq $Exception) { return $null }
    return [pscustomobject][ordered]@{
        Type = $Exception.GetType().FullName
        Message = $Exception.Message
        StackTrace = $Exception.StackTrace
        InnerException = ConvertTo-RecoveryDiscoveryException `
            -Exception $Exception.InnerException
    }
}

function ConvertTo-RecoveryDiscoveryErrorRecord {
    param ([Parameter(Mandatory)][Management.Automation.ErrorRecord]$ErrorRecord)

    $invocation = $ErrorRecord.InvocationInfo
    return [pscustomobject][ordered]@{
        Exception = ConvertTo-RecoveryDiscoveryException $ErrorRecord.Exception
        FullyQualifiedErrorId = $ErrorRecord.FullyQualifiedErrorId
        CategoryInfo = [string]$ErrorRecord.CategoryInfo
        ScriptName = $(if ($null -eq $invocation) { $null } else { $invocation.ScriptName })
        LineNumber = $(if ($null -eq $invocation) { $null } else { $invocation.ScriptLineNumber })
        PositionMessage = $(if ($null -eq $invocation) { $null } else { $invocation.PositionMessage })
        ScriptStackTrace = $ErrorRecord.ScriptStackTrace
    }
}

function New-RecoveryDiscoveryError {
    param (
        [string]$Phase,
        [string]$Message,
        [AllowNull()][Management.Automation.ErrorRecord]$ErrorRecord
    )

    [pscustomobject][ordered]@{
        Phase = $Phase
        Message = $Message
        Diagnostics = $(if ($null -eq $ErrorRecord) { $null } else {
                ConvertTo-RecoveryDiscoveryErrorRecord $ErrorRecord
            })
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
    if ($disks[0].IsBoot -eq $true -or $disks[0].IsSystem -eq $true -or
            $partitions[0].IsBoot -eq $true -or $partitions[0].IsSystem -eq $true) {
        throw "Evidence path '$Path' is on a boot or system disk and is not eligible for analytics output."
    }
    # TODO(pre-1.0): 'SCSI'/'SAS' were added only so Hyper-V-attached virtual
    # disks (confirmed to report BusType SAS, not USB/SD/MMC, on a Gen2 VM)
    # pass this check for VM testing. Remove both before the 1.0 release so
    # evidence dumps are restricted to real external USB/SD/MMC media again,
    # per docs/qualification/phase1-laptop-runbook.md.
    if ([string]$disks[0].BusType -notin @('USB', 'SD', 'MMC', 'SCSI', 'SAS')) {
        throw "Evidence path '$Path' is not on an eligible USB, SD, MMC, SCSI, or SAS disk."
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
Write-Host '[INFO] Read-only recovery discovery started.'
if (-not $sessionReady) {
    $errors.Add((New-RecoveryDiscoveryError `
                -Phase 'Session' `
                -Message 'A supported PlatformContext with a non-empty session identity is required for command discovery.'))
}

try {
    Write-RecoveryDiscoveryStep 1 4 'Running WinPE runtime qualification.'
    $qualificationScript = Join-Path $PlatformRoot `
        'src\Qualification\Test-RecoveryPlatform.ps1'
    $runtimeQualification = & $qualificationScript `
        -PlatformRoot $PlatformRoot `
        -NoThrow
}
catch {
    $errors.Add((New-RecoveryDiscoveryError `
                -Phase 'RuntimeQualification' `
                -Message $_.Exception.Message `
                -ErrorRecord $_))
}

if ($sessionReady) {
    try {
        Write-RecoveryDiscoveryStep 2 4 'Running cached platform prerequisite checks.'
        $preflight = Recovery.Commands\Invoke-RecoveryCommand `
            -Name 'platform.preflight' `
            -Context $PlatformContext
    }
    catch {
        $errors.Add((New-RecoveryDiscoveryError `
                    -Phase 'Preflight' `
                    -Message $_.Exception.Message `
                    -ErrorRecord $_))
    }

    try {
        Write-RecoveryDiscoveryStep 3 4 'Taking a fresh storage inventory.'
        $inventoryResult = Recovery.Commands\Invoke-RecoveryCommand `
            -Name 'storage.inventory' `
            -Context $PlatformContext `
            -Parameters @{ IncludeProtectionAssessment = $true }
        if ($inventoryResult.Status -ne 'Succeeded') {
            throw "storage.inventory returned status '$($inventoryResult.Status)'."
        }
        $inventory = $inventoryResult.Data
    }
    catch {
        $errors.Add((New-RecoveryDiscoveryError `
                    -Phase 'StorageInventory' `
                    -Message $_.Exception.Message `
                    -ErrorRecord $_))
    }
}

if ($null -ne $inventory) {
    try {
        Write-RecoveryDiscoveryStep 4 4 'Discovering offline Windows installations.'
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
                    -Message $_.Exception.Message `
                    -ErrorRecord $_))
    }
}

$qualificationPassed = $null -ne $runtimeQualification -and
    [bool]$runtimeQualification.Passed
$preflightPassed = $null -ne $preflight -and $preflight.Status -eq 'Succeeded'
$discoveryPassed = $null -ne $inventory -and
    @($errors | Where-Object Phase -in @('StorageInventory', 'WindowsDiscovery')).Count -eq 0
$boundedInventory = ConvertTo-RecoveryDiscoveryInventory $inventory
$boundedWindows = ConvertTo-RecoveryDiscoveryWindowsInstallations $windowsInstallations
$result = [pscustomobject][ordered]@{
    SchemaId = 'winpe-recovery.discovery-qualification'
    SchemaVersion = '2.1'
    CollectedAtUtc = (Get-RecoveryUtcNow).ToString('o')
    Time = Get-RecoveryTimeStatus
    PlatformRoot = $PlatformRoot
    SessionReady = $sessionReady
    QualificationPassed = $qualificationPassed
    PreflightPassed = $preflightPassed
    DiscoveryPassed = $discoveryPassed
    Passed = $sessionReady -and $qualificationPassed -and
        $preflightPassed -and $discoveryPassed
    RuntimeIdentity = if ($sessionReady) {
        ConvertTo-RecoveryDiscoveryRuntimeIdentity $PlatformContext $PlatformRoot
    } else { $null }
    RuntimeQualification = $runtimeQualification
    Preflight = $preflight
    StorageInventory = $boundedInventory
    WindowsInstallations = $boundedWindows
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
        $stamp = Get-RecoveryTimestamp -Format 'yyyyMMddTHHmmssZ'
        $jsonPath = Join-Path $directory "discovery-qualification-$stamp.json"
        $textPath = Join-Path $directory "discovery-qualification-$stamp.txt"
        $result.Evidence = [pscustomobject][ordered]@{
            Directory = $directory
            JsonPath = $jsonPath
            TextPath = $textPath
        }
        Import-Module (Join-Path $PSScriptRoot 'Recovery.AnalyticsSerialization.psm1') -ErrorAction Stop
        $json = ConvertTo-RecoveryEvidenceValue $result | ConvertTo-Json -Depth 30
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
                    -Message $_.Exception.Message `
                    -ErrorRecord $_))
        $result.Errors = $errors.ToArray()
    }
}

$collectorTimer.Stop()
Write-Host ('[OK] Read-only discovery completed in {0:N2}s. Passed={1}; Errors={2}; Evidence={3}' -f `
        $collectorTimer.Elapsed.TotalSeconds, $result.Passed, @($result.Errors).Count,
        $(if ($null -eq $result.Evidence) { 'not written' } else { $result.Evidence.JsonPath }))
$result
