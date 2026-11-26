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
$timeModule = Join-Path $PlatformRoot 'src\Core\Time\Prime.Time.psd1'
Import-Module $timeModule -ErrorAction Stop
$collectorTimer = [Diagnostics.Stopwatch]::StartNew()

function Write-PrimeDiscoveryStep {
    param ([int]$Step, [int]$Total, [string]$Message)

    Write-Host ('[STEP {0}/{1}] [{2:N2}s] {3}' -f `
            $Step, $Total, $collectorTimer.Elapsed.TotalSeconds, $Message)
}

function Get-PrimeDiscoveryProperty {
    param ([AllowNull()][object]$InputObject, [string]$Name)

    if ($null -eq $InputObject) { return $null }
    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return $property.Value
}

function ConvertTo-PrimeDiscoveryStringArray {
    param ([AllowNull()][object]$Value)
    if ($null -eq $Value) { return @() }
    return @($Value | ForEach-Object { [string]$_ } | Where-Object {
            -not [string]::IsNullOrWhiteSpace($_)
        })
}

function ConvertTo-PrimeDiscoveryRuntimeIdentity {
    param ([object]$Context, [string]$ResolvedPlatformRoot)

    $identity = Get-PrimeDiscoveryProperty $Context 'RuntimeIdentity'
    $environment = Get-PrimeDiscoveryProperty $Context 'Environment'
    $profile = Get-PrimeDiscoveryProperty $identity 'BuildProfile'
    return [pscustomobject][ordered]@{
        ContextVersion = Get-PrimeDiscoveryProperty $Context 'ContextVersion'
        SessionId = [string](Get-PrimeDiscoveryProperty $Context 'SessionId')
        PlatformRoot = $ResolvedPlatformRoot
        Platform = Get-PrimeDiscoveryProperty $environment 'Platform'
        IsWinPE = Get-PrimeDiscoveryProperty $environment 'IsWinPE'
        PowerShellVersion = Get-PrimeDiscoveryProperty $environment 'PowerShellVersion'
        ProcessArchitecture = Get-PrimeDiscoveryProperty $environment 'ProcessArchitecture'
        BuildIdentity = if ($null -eq $identity) { $null } else {
            [pscustomobject][ordered]@{
                SchemaId = Get-PrimeDiscoveryProperty $identity 'SchemaId'
                SchemaVersion = Get-PrimeDiscoveryProperty $identity 'SchemaVersion'
                PlatformVersion = Get-PrimeDiscoveryProperty $identity 'PlatformVersion'
                GitCommit = Get-PrimeDiscoveryProperty $identity 'GitCommit'
                SourceTreeDirty = Get-PrimeDiscoveryProperty $identity 'SourceTreeDirty'
                SourceTreeStatus = Get-PrimeDiscoveryProperty $identity 'SourceTreeStatus'
                BuildTimestampUtc = Get-PrimeDiscoveryProperty $identity 'BuildTimestampUtc'
                Architecture = Get-PrimeDiscoveryProperty $identity 'Architecture'
                AdkVersion = Get-PrimeDiscoveryProperty $identity 'AdkVersion'
                WinPEVersion = Get-PrimeDiscoveryProperty $identity 'WinPEVersion'
                Language = Get-PrimeDiscoveryProperty $identity 'Language'
                ProfileId = Get-PrimeDiscoveryProperty $profile 'Id'
                ProfileVersion = Get-PrimeDiscoveryProperty $profile 'Version'
            }
        }
    }
}

function ConvertTo-PrimeDiscoveryInventory {
    param ([AllowNull()][object]$Inventory)

    if ($null -eq $Inventory) { return $null }
    $disks = @((Get-PrimeDiscoveryProperty $Inventory 'Disks') | ForEach-Object {
            [pscustomobject][ordered]@{
                DiskNumber = Get-PrimeDiscoveryProperty $_ 'DiskNumber'
                StableId = Get-PrimeDiscoveryProperty $_ 'StableId'
                IdentityKind = Get-PrimeDiscoveryProperty $_ 'IdentityKind'
                FriendlyName = Get-PrimeDiscoveryProperty $_ 'FriendlyName'
                Manufacturer = Get-PrimeDiscoveryProperty $_ 'Manufacturer'
                Model = Get-PrimeDiscoveryProperty $_ 'Model'
                SerialNumber = Get-PrimeDiscoveryProperty $_ 'SerialNumber'
                UniqueId = Get-PrimeDiscoveryProperty $_ 'UniqueId'
                Guid = Get-PrimeDiscoveryProperty $_ 'Guid'
                SizeBytes = Get-PrimeDiscoveryProperty $_ 'SizeBytes'
                BusType = Get-PrimeDiscoveryProperty $_ 'BusType'
                PartitionStyle = Get-PrimeDiscoveryProperty $_ 'PartitionStyle'
                OperationalStatus = ConvertTo-PrimeDiscoveryStringArray `
                    (Get-PrimeDiscoveryProperty $_ 'OperationalStatus')
                HealthStatus = Get-PrimeDiscoveryProperty $_ 'HealthStatus'
                IsBoot = Get-PrimeDiscoveryProperty $_ 'IsBoot'
                IsSystem = Get-PrimeDiscoveryProperty $_ 'IsSystem'
                IsOffline = Get-PrimeDiscoveryProperty $_ 'IsOffline'
                IsReadOnly = Get-PrimeDiscoveryProperty $_ 'IsReadOnly'
                IsInternal = Get-PrimeDiscoveryProperty $_ 'IsInternal'
                IsExternal = Get-PrimeDiscoveryProperty $_ 'IsExternal'
                IsRemovable = Get-PrimeDiscoveryProperty $_ 'IsRemovable'
                AddressableForMutation = Get-PrimeDiscoveryProperty `
                    $_ 'AddressableForMutation'
                ProtectedReasons = ConvertTo-PrimeDiscoveryStringArray `
                    (Get-PrimeDiscoveryProperty $_ 'ProtectedReasons')
                IsEligibleForGuardedMutation = Get-PrimeDiscoveryProperty $_ 'IsEligibleForGuardedMutation'
                SafetyFlags = ConvertTo-PrimeDiscoveryStringArray `
                    (Get-PrimeDiscoveryProperty $_ 'SafetyFlags')
                Location = Get-PrimeDiscoveryProperty $_ 'Location'
                DevicePath = Get-PrimeDiscoveryProperty $_ 'DevicePath'
            }
        })
    $partitions = @((Get-PrimeDiscoveryProperty $Inventory 'Partitions') | ForEach-Object {
            [pscustomobject][ordered]@{
                DiskNumber = Get-PrimeDiscoveryProperty $_ 'DiskNumber'
                PartitionNumber = Get-PrimeDiscoveryProperty $_ 'PartitionNumber'
                StableId = Get-PrimeDiscoveryProperty $_ 'StableId'
                ParentDiskStableId = Get-PrimeDiscoveryProperty $_ 'ParentDiskStableId'
                IdentityKind = Get-PrimeDiscoveryProperty $_ 'IdentityKind'
                IdentityIsNative = Get-PrimeDiscoveryProperty $_ 'IdentityIsNative'
                Guid = Get-PrimeDiscoveryProperty $_ 'Guid'
                Type = Get-PrimeDiscoveryProperty $_ 'Type'
                GptType = Get-PrimeDiscoveryProperty $_ 'GptType'
                MbrType = Get-PrimeDiscoveryProperty $_ 'MbrType'
                PartitionRole = Get-PrimeDiscoveryProperty $_ 'PartitionRole'
                SizeBytes = Get-PrimeDiscoveryProperty $_ 'SizeBytes'
                OffsetBytes = Get-PrimeDiscoveryProperty $_ 'OffsetBytes'
                DriveLetter = Get-PrimeDiscoveryProperty $_ 'DriveLetter'
                AccessPaths = ConvertTo-PrimeDiscoveryStringArray `
                    (Get-PrimeDiscoveryProperty $_ 'AccessPaths')
                FileSystem = Get-PrimeDiscoveryProperty $_ 'FileSystem'
                FileSystemLabel = Get-PrimeDiscoveryProperty $_ 'FileSystemLabel'
                SizeRemainingBytes = Get-PrimeDiscoveryProperty $_ 'SizeRemainingBytes'
                VolumePath = Get-PrimeDiscoveryProperty $_ 'VolumePath'
                VolumeHealthStatus = Get-PrimeDiscoveryProperty $_ 'VolumeHealthStatus'
                VolumeOperationalStatus = ConvertTo-PrimeDiscoveryStringArray `
                    (Get-PrimeDiscoveryProperty $_ 'VolumeOperationalStatus')
                VolumeSemanticState = Get-PrimeDiscoveryProperty `
                    $_ 'VolumeSemanticState'
                BitLockerAssessment = Get-PrimeDiscoveryProperty `
                    $_ 'BitLockerAssessment'
                IsActive = Get-PrimeDiscoveryProperty $_ 'IsActive'
                IsBoot = Get-PrimeDiscoveryProperty $_ 'IsBoot'
                IsSystem = Get-PrimeDiscoveryProperty $_ 'IsSystem'
                IsHidden = Get-PrimeDiscoveryProperty $_ 'IsHidden'
                IsOffline = Get-PrimeDiscoveryProperty $_ 'IsOffline'
                IsReadOnly = Get-PrimeDiscoveryProperty $_ 'IsReadOnly'
                NoDefaultDriveLetter = Get-PrimeDiscoveryProperty $_ 'NoDefaultDriveLetter'
                AddressableForMutation = Get-PrimeDiscoveryProperty `
                    $_ 'AddressableForMutation'
                ProtectedReasons = ConvertTo-PrimeDiscoveryStringArray `
                    (Get-PrimeDiscoveryProperty $_ 'ProtectedReasons')
                IsEligibleForGuardedMutation = Get-PrimeDiscoveryProperty $_ 'IsEligibleForGuardedMutation'
                SafetyFlags = ConvertTo-PrimeDiscoveryStringArray `
                    (Get-PrimeDiscoveryProperty $_ 'SafetyFlags')
            }
        })
    return [pscustomobject][ordered]@{
        DetectedAtUtc = Get-PrimeDiscoveryProperty $Inventory 'DetectedAtUtc'
        StorageCmdletsAvailable = Get-PrimeDiscoveryProperty $Inventory 'StorageCmdletsAvailable'
        Disks = $disks
        Partitions = $partitions
    }
}

function ConvertTo-PrimeDiscoveryWindowsInstallations {
    param ([object[]]$Installations)

    return @($Installations | ForEach-Object {
            $hasSoftware = [bool](Get-PrimeDiscoveryProperty $_ 'HasSoftwareHive')
            $windowsPath = Get-PrimeDiscoveryProperty $_ 'WindowsPath'
            $assessment = Get-PrimeDiscoveryProperty $_ 'BitLockerAssessment'
            if ($null -eq $assessment) {
                $assessment = Prime.Storage\Get-PrimeBitLockerAssessment `
                    -MountPoint ([string](Get-PrimeDiscoveryProperty $_ 'RootPath'))
            }
            $assessmentStatus = [string](Get-PrimeDiscoveryProperty $assessment 'Status')
            $assessmentError = Get-PrimeDiscoveryProperty $assessment 'Error'
            $isAccessible = Get-PrimeDiscoveryProperty $_ 'IsAccessible'
            if ($null -eq $isAccessible) { $isAccessible = $true }
            [pscustomobject][ordered]@{
                RootPath = Get-PrimeDiscoveryProperty $_ 'RootPath'
                WindowsPath = $windowsPath
                DiskNumber = Get-PrimeDiscoveryProperty $_ 'DiskNumber'
                PartitionNumber = Get-PrimeDiscoveryProperty $_ 'PartitionNumber'
                DiskStableId = Get-PrimeDiscoveryProperty $_ 'DiskStableId'
                PartitionStableId = Get-PrimeDiscoveryProperty $_ 'PartitionStableId'
                SystemHivePath = Get-PrimeDiscoveryProperty $_ 'SystemHivePath'
                SoftwareHivePath = if ($hasSoftware -and $windowsPath) {
                    Join-Path $windowsPath 'System32\Config\SOFTWARE'
                } else { $null }
                HasSoftwareHive = $hasSoftware
                WindowsPresence = Get-PrimeDiscoveryProperty $_ 'WindowsPresence'
                IsAccessible = [bool]$isAccessible
                AccessStatus = $(if ($assessmentStatus -eq 'EncryptedLocked') {
                        'EncryptedLocked'
                    }
                    elseif ($isAccessible) { 'Accessible' }
                    else { 'Inaccessible' })
                BitLockerStatus = $assessmentStatus
                BitLockerAssessment = $assessment
                QualificationErrors = $(if ($assessmentStatus -eq 'AssessmentFailed') {
                        @([string](Get-PrimeDiscoveryProperty $assessmentError 'Message'))
                    }
                    else { @() })
            }
        })
}

function ConvertTo-PrimeDiscoveryException {
    param ([AllowNull()][System.Exception]$Exception)

    if ($null -eq $Exception) { return $null }
    return [pscustomobject][ordered]@{
        Type = $Exception.GetType().FullName
        Message = $Exception.Message
        StackTrace = $Exception.StackTrace
        InnerException = ConvertTo-PrimeDiscoveryException `
            -Exception $Exception.InnerException
    }
}

function ConvertTo-PrimeDiscoveryErrorRecord {
    param ([Parameter(Mandatory)][Management.Automation.ErrorRecord]$ErrorRecord)

    $invocation = $ErrorRecord.InvocationInfo
    return [pscustomobject][ordered]@{
        Exception = ConvertTo-PrimeDiscoveryException $ErrorRecord.Exception
        FullyQualifiedErrorId = $ErrorRecord.FullyQualifiedErrorId
        CategoryInfo = [string]$ErrorRecord.CategoryInfo
        ScriptName = $(if ($null -eq $invocation) { $null } else { $invocation.ScriptName })
        LineNumber = $(if ($null -eq $invocation) { $null } else { $invocation.ScriptLineNumber })
        PositionMessage = $(if ($null -eq $invocation) { $null } else { $invocation.PositionMessage })
        ScriptStackTrace = $ErrorRecord.ScriptStackTrace
    }
}

function New-PrimeDiscoveryError {
    param (
        [string]$Phase,
        [string]$Message,
        [AllowNull()][Management.Automation.ErrorRecord]$ErrorRecord
    )

    [pscustomobject][ordered]@{
        Phase = $Phase
        Message = $Message
        Diagnostics = $(if ($null -eq $ErrorRecord) { $null } else {
                ConvertTo-PrimeDiscoveryErrorRecord $ErrorRecord
            })
    }
}

function Test-PrimeDiscoverySessionIdentity {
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

function Resolve-PrimeExternalEvidenceDirectory {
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
$sessionReady = Test-PrimeDiscoverySessionIdentity -Context $PlatformContext
Write-Host '[INFO] Read-only recovery discovery started.'
if (-not $sessionReady) {
    $errors.Add((New-PrimeDiscoveryError `
                -Phase 'Session' `
                -Message 'A supported PlatformContext with a non-empty session identity is required for command discovery.'))
}

try {
    Write-PrimeDiscoveryStep 1 4 'Running WinPE runtime qualification.'
    $qualificationScript = Join-Path $PlatformRoot `
        'src\Qualification\Test-PrimePlatform.ps1'
    $runtimeQualification = & $qualificationScript `
        -PlatformRoot $PlatformRoot `
        -NoThrow
}
catch {
    $errors.Add((New-PrimeDiscoveryError `
                -Phase 'RuntimeQualification' `
                -Message $_.Exception.Message `
                -ErrorRecord $_))
}

if ($sessionReady) {
    try {
        Write-PrimeDiscoveryStep 2 4 'Running cached platform prerequisite checks.'
        $preflight = Prime.Commands\Invoke-PrimeCommand `
            -Name 'platform.preflight' `
            -Context $PlatformContext
    }
    catch {
        $errors.Add((New-PrimeDiscoveryError `
                    -Phase 'Preflight' `
                    -Message $_.Exception.Message `
                    -ErrorRecord $_))
    }

    try {
        Write-PrimeDiscoveryStep 3 4 'Taking a fresh storage inventory.'
        $inventoryResult = Prime.Commands\Invoke-PrimeCommand `
            -Name 'storage.inventory' `
            -Context $PlatformContext `
            -Parameters @{ IncludeProtectionAssessment = $true }
        if ($inventoryResult.Status -ne 'Succeeded') {
            throw "storage.inventory returned status '$($inventoryResult.Status)'."
        }
        $inventory = $inventoryResult.Data
    }
    catch {
        $errors.Add((New-PrimeDiscoveryError `
                    -Phase 'StorageInventory' `
                    -Message $_.Exception.Message `
                    -ErrorRecord $_))
    }
}

if ($null -ne $inventory) {
    try {
        Write-PrimeDiscoveryStep 4 4 'Discovering offline Windows installations.'
        $storageModule = Join-Path $PlatformRoot 'src\Storage\Prime.Storage.psd1'
        Import-Module $storageModule -ErrorAction Stop
        $windowsInstallations = @(
            Prime.Storage\Get-PrimeWindowsInstallation `
                -Inventory $inventory
        )
    }
    catch {
        $errors.Add((New-PrimeDiscoveryError `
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
$boundedInventory = ConvertTo-PrimeDiscoveryInventory $inventory
$boundedWindows = ConvertTo-PrimeDiscoveryWindowsInstallations $windowsInstallations
$result = [pscustomobject][ordered]@{
    SchemaId = 'evac.discovery-qualification'
    SchemaVersion = '2.1'
    CollectedAtUtc = (Get-PrimeUtcNow).ToString('o')
    Time = Get-PrimeTimeStatus
    PlatformRoot = $PlatformRoot
    SessionReady = $sessionReady
    QualificationPassed = $qualificationPassed
    PreflightPassed = $preflightPassed
    DiscoveryPassed = $discoveryPassed
    Passed = $sessionReady -and $qualificationPassed -and
        $preflightPassed -and $discoveryPassed
    RuntimeIdentity = if ($sessionReady) {
        ConvertTo-PrimeDiscoveryRuntimeIdentity $PlatformContext $PlatformRoot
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
        $directory = Resolve-PrimeExternalEvidenceDirectory `
            -Path $EvidenceDirectory `
            -Inventory $inventory
        [void][IO.Directory]::CreateDirectory($directory)
        $stamp = Get-PrimeTimestamp -Format 'yyyyMMddTHHmmssZ'
        $jsonPath = Join-Path $directory "discovery-qualification-$stamp.json"
        $textPath = Join-Path $directory "discovery-qualification-$stamp.txt"
        $result.Evidence = [pscustomobject][ordered]@{
            Directory = $directory
            JsonPath = $jsonPath
            TextPath = $textPath
        }
        Import-Module (Join-Path $PSScriptRoot 'Prime.AnalyticsSerialization.psm1') -ErrorAction Stop
        $json = ConvertTo-PrimeEvidenceValue $result | ConvertTo-Json -Depth 30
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
        $errors.Add((New-PrimeDiscoveryError `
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
