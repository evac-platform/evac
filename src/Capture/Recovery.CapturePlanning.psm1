#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$srcRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $srcRoot 'Core/Time/Recovery.Time.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Core/Operations/Recovery.Core.psd1') `
    -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Repositories/Recovery.Repositories.psd1') `
    -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Storage/Recovery.Storage.psd1') `
    -ErrorAction Stop

function Get-RecoveryCaptureStorageBinding {
    <# .SYNOPSIS Validates explicit capture identities without selecting a target. #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][string]$SourceRoot,
        [Parameter(Mandatory)][string]$SourcePartitionStableId,
        [Parameter(Mandatory)][string]$SourceDiskStableId,
        [Parameter(Mandatory)][UInt64]$SourceSizeBytes,
        [Parameter(Mandatory)][string]$RepositoryPath,
        [Parameter(Mandatory)][string]$DestinationPartitionStableId,
        [Parameter(Mandatory)][string]$DestinationDiskStableId,
        [switch]$AllowVirtualFixture,
        [object]$Inventory = (Get-RecoveryStorageInventory)
    )
    if ($SourceDiskStableId -ieq $DestinationDiskStableId) {
        throw 'Capture source and destination must be on different physical disks.'
    }
    # Keep partition capacity as the identity check. WIM captures files, so
    # estimate destination space from allocated bytes without assuming compression.
    [UInt64]$requiredFreeBytes = $SourceSizeBytes
    $spaceEstimateBasis = 'PartitionCapacityFallback'
    foreach ($selection in @(
            @{ Path = $SourceRoot; PartitionId = $SourcePartitionStableId; DiskId = $SourceDiskStableId; IsSource = $true }
            @{ Path = $RepositoryPath; PartitionId = $DestinationPartitionStableId; DiskId = $DestinationDiskStableId; IsSource = $false }
        )) {
        Assert-RecoveryCaptureStableIdentity $selection.PartitionId 'PartitionStableId'
        Assert-RecoveryCaptureStableIdentity $selection.DiskId 'DiskStableId' -Inventory $Inventory
        $disks = @($Inventory.Disks | Where-Object { $_.StableId -ieq $selection.DiskId })
        $partitions = @($Inventory.Partitions | Where-Object { $_.StableId -ieq $selection.PartitionId })
        if ($disks.Count -ne 1 -or $partitions.Count -ne 1 -or
                $null -eq $disks[0].DiskNumber -or
                $partitions[0].DiskNumber -ne $disks[0].DiskNumber -or
                @($Inventory.Disks | Where-Object { $_.DiskNumber -eq $disks[0].DiskNumber }).Count -ne 1) {
            throw 'Capture physical disk/partition identity is missing, ambiguous, or changed after simulation.'
        }
        if (-not $AllowVirtualFixture -and
                [string]$disks[0].BusType -notin @('USB', 'SATA', 'ATA', 'NVMe', 'SAS', 'SCSI', 'RAID', 'SD', 'MMC', '1394')) {
            throw 'Capture requires directly identified local storage; virtual, pooled, and unknown backing storage is unsupported.'
        }
        if ($selection.IsSource -and
                ([UInt64]$partitions[0].SizeBytes -ne $SourceSizeBytes -or
                 $partitions[0].IsBoot -eq $true -or $disks[0].IsBoot -eq $true)) {
            throw 'The source partition size changed after simulation or contains the running Windows installation.'
        }
        if ($selection.IsSource) {
            $sourceRemaining = $partitions[0].PSObject.Properties['SizeRemainingBytes']
            if ($null -ne $sourceRemaining -and $null -ne $sourceRemaining.Value -and
                    [decimal]$sourceRemaining.Value -ge 0 -and
                    [decimal]$sourceRemaining.Value -le $SourceSizeBytes) {
                [decimal]$occupied = $SourceSizeBytes - [UInt64]$sourceRemaining.Value
                # Ten percent plus a minimum 256 MiB allowance for WIM metadata.
                $margin = [Math]::Max([decimal]268435456, [Math]::Ceiling($occupied / 10))
                $requiredFreeBytes = [UInt64]($occupied + $margin)
                $spaceEstimateBasis = 'OccupiedBytesWithMargin'
            }
        }
        $path = [IO.Path]::GetFullPath($selection.Path).TrimEnd('\', '/')
        $matches = @()
        foreach ($partition in $Inventory.Partitions) {
            foreach ($access in @($partition.AccessPaths)) {
                if ([string]::IsNullOrWhiteSpace([string]$access)) { continue }
                $root = [IO.Path]::GetFullPath([string]$access).TrimEnd('\', '/')
                if ($path -ieq $root -or $path.StartsWith(
                        $root + [IO.Path]::DirectorySeparatorChar,
                        [StringComparison]::OrdinalIgnoreCase)) {
                    $matches += [pscustomobject]@{ Partition = $partition; Root = $root }
                }
            }
        }
        # The most specific native access path owns a nested mount point.
        $matches = @($matches | Sort-Object { $_.Root.Length } -Descending)
        if ($matches.Count -eq 0 -or
                $matches[0].Partition.StableId -ine $selection.PartitionId -or
                @($matches | Where-Object {
                    $_.Root.Length -eq $matches[0].Root.Length -and
                    $_.Partition.StableId -ine $selection.PartitionId
                }).Count -gt 0 -or
                ($selection.IsSource -and $path -ine $matches[0].Root)) {
            throw 'Capture path does not match the explicitly selected partition access path.'
        }
        # Reject redirects beneath a Storage-provided volume access root.
        $cursor = [IO.Path]::GetFullPath($selection.Path)
        while ($cursor.TrimEnd('\', '/') -ine $matches[0].Root) {
            $item = Get-Item -LiteralPath $cursor -Force -ErrorAction Stop
            if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw 'Capture repository paths must not traverse reparse points.'
            }
            $cursor = Split-Path -Parent $cursor
            if ([string]::IsNullOrWhiteSpace($cursor)) { throw 'Cannot validate capture path ancestry.' }
        }
        if (-not $selection.IsSource -and
                ($partitions[0].FileSystem -ine 'NTFS' -or $disks[0].IsReadOnly -eq $true -or
                 $partitions[0].IsReadOnly -eq $true)) {
            throw 'Initial physical capture requires a writable NTFS destination partition.'
        }
        if (-not $selection.IsSource) {
            $diskHealthProperty = $disks[0].PSObject.Properties['HealthStatus']
            $diskStatusProperty = $disks[0].PSObject.Properties['OperationalStatus']
            [string[]]$diskStatuses = if ($null -eq $diskStatusProperty) { @() } else {
                @($diskStatusProperty.Value | ForEach-Object { [string]$_ })
            }
            if (-not $AllowVirtualFixture -and
                    ($null -eq $diskHealthProperty -or
                     [string]$diskHealthProperty.Value -ne 'Healthy' -or
                     $diskStatuses.Count -eq 0 -or
                     @($diskStatuses | Where-Object { $_ -notin @('Online', 'OK') }).Count -gt 0)) {
                throw 'Initial physical capture requires a destination disk with Healthy/Online status.'
            }
            $healthProperty = $partitions[0].PSObject.Properties['VolumeHealthStatus']
            $statusProperty = $partitions[0].PSObject.Properties['VolumeOperationalStatus']
            [string[]]$volumeStatuses = if ($null -eq $statusProperty) { @() } else {
                @($statusProperty.Value | ForEach-Object { [string]$_ })
            }
            if (-not $AllowVirtualFixture -and
                    ($null -eq $healthProperty -or
                     [string]$healthProperty.Value -ne 'Healthy' -or
                     $volumeStatuses.Count -eq 0 -or
                     @($volumeStatuses | Where-Object { $_ -ne 'OK' }).Count -gt 0)) {
                throw 'Initial physical capture requires a destination volume with Healthy/OK filesystem status.'
            }
            $remainingProperty = $partitions[0].PSObject.Properties['SizeRemainingBytes']
            if (-not $AllowVirtualFixture -and
                    ($null -eq $remainingProperty -or $null -eq $remainingProperty.Value -or
                     [UInt64]$remainingProperty.Value -lt $requiredFreeBytes)) {
                throw "Capture requires destination free space of at least $requiredFreeBytes bytes ($spaceEstimateBasis). This is an estimate without compression savings."
            }
        }
    }
    return [pscustomobject][ordered]@{
        SourceDiskStableId = $SourceDiskStableId
        DestinationDiskStableId = $DestinationDiskStableId
        DestinationPartitionStableId = $DestinationPartitionStableId
        QualificationFixture = [bool]$AllowVirtualFixture
        RequiredFreeBytes = $requiredFreeBytes
        SpaceEstimateBasis = $spaceEstimateBasis
    }
}


function Resolve-RecoveryCapturePath {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Path
    )

    $expanded = [Environment]::ExpandEnvironmentVariables($Path)
    if (-not [System.IO.Path]::IsPathRooted($expanded)) {
        $expanded = Join-Path (Get-Location).ProviderPath $expanded
    }
    return [System.IO.Path]::GetFullPath($expanded)
}


function Test-RecoveryCapturePathWithin {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Directory
    )

    $resolvedPath = [System.IO.Path]::GetFullPath($Path)
    $resolvedDirectory = [System.IO.Path]::GetFullPath($Directory).TrimEnd(
        [System.IO.Path]::DirectorySeparatorChar,
        [System.IO.Path]::AltDirectorySeparatorChar
    )
    return $resolvedPath.StartsWith(
        $resolvedDirectory + [System.IO.Path]::DirectorySeparatorChar,
        [StringComparison]::OrdinalIgnoreCase
    )
}


function Get-RecoveryCaptureProperty {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$InputObject,
        [Parameter(Mandatory)][string]$Name
    )

    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) {
        return $null
    }
    return $property.Value
}


function Assert-RecoveryCaptureLayoutSnapshot {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$LayoutSnapshot,
        [Parameter(Mandatory)][string]$SourceDiskStableId
    )

    $layoutDiskId = [string](Get-RecoveryCaptureProperty `
        -InputObject $LayoutSnapshot `
        -Name 'DiskStableId')
    $partitions = @(Get-RecoveryCaptureProperty `
        -InputObject $LayoutSnapshot `
        -Name 'Partitions')
    if ([string]::IsNullOrWhiteSpace($layoutDiskId) -or
            -not $layoutDiskId.Equals(
                $SourceDiskStableId,
                [StringComparison]::Ordinal
            )) {
        throw 'RecoverySnapshot layout must bind the explicitly selected stable disk identity.'
    }
    if ($partitions.Count -eq 0) {
        throw 'RecoverySnapshot requires a non-empty semantic partition layout snapshot.'
    }
}


function Assert-RecoveryCaptureStableIdentity {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][string]$Identity,
        [Parameter(Mandatory)][string]$Kind,
        [AllowNull()][object]$Inventory = $null
    )

    $numericStableDisk = $Kind -like '*DiskStableId' -and $null -ne $Inventory -and
        @($Inventory.Disks | Where-Object { [string]$_.StableId -ieq $Identity }).Count -eq 1
    if ([string]::IsNullOrWhiteSpace($Identity) -or
            ($Identity -match '^\d+$' -and -not $numericStableDisk) -or
            $Identity -match '^[A-Za-z]:?[\\/]?$') {
        throw "$Kind must be a stable identity, not a disk number or drive letter."
    }
}


function New-RecoveryOfflineCapturePlan {
    <#
    .SYNOPSIS
    Creates a non-executing, provider-bound offline Windows capture plan.

    .DESCRIPTION
    Requires an explicit source root and stable partition identity plus an
    explicit repository identity/path. It plans output only beneath the
    repository staging directory. It does not run DISM, create directories,
    publish an Image Set, or infer a source from a drive letter or disk order.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateSet(
            'GeneralizedDeployment',
            'RecoverySnapshot',
            'WindowsVolumeCapture'
        )]
        [string]$CaptureType,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$SourceRoot,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$SourcePartitionStableId,

        [string]$SourceDiskStableId,

        [string]$DestinationDiskStableId,

        [string]$DestinationPartitionStableId,

        [Parameter(Mandatory)]
        [ValidateRange(1, [UInt64]::MaxValue)]
        [UInt64]$SourceSizeBytes,

        [Parameter(Mandatory)]
        [Guid]$RepositoryId,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$RepositoryPath,

        [Parameter(Mandatory)]
        [ValidatePattern('^[a-z0-9][a-z0-9.-]+$')]
        [string]$ProviderId,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [ValidateLength(1, 200)]
        [string]$FriendlyName,

        [ValidateSet('Speed','Balanced','Maximum')]
        [string]$Compression = 'Balanced',

        [UInt64]$RepositoryMaximumFileBytes = 0,

        [object]$LayoutSnapshot,

        [switch]$ConfirmGeneralized,

        [switch]$ConflictingGeneralizationEvidence,

        [switch]$OverrideConflictingGeneralizationEvidence,

        [Guid]$OperationId = [Guid]::NewGuid(),

        [Guid]$ImageSetId = [Guid]::NewGuid(),

        [switch]$QualificationFixture
    )

    if ($RepositoryId -eq [Guid]::Empty -or
            $OperationId -eq [Guid]::Empty -or
            $ImageSetId -eq [Guid]::Empty) {
        throw 'Repository, operation, and Image Set identities must be non-empty UUIDs.'
    }
    Assert-RecoveryCaptureStableIdentity `
        -Identity $SourcePartitionStableId `
        -Kind 'SourcePartitionStableId'
    if (-not [string]::IsNullOrWhiteSpace($SourceDiskStableId)) {
        Assert-RecoveryCaptureStableIdentity `
            -Identity $SourceDiskStableId `
            -Kind 'SourceDiskStableId' `
            -Inventory $(if ($SourceDiskStableId -match '^\d+$') { Get-RecoveryStorageInventory })
    }
    $resolvedSource = Resolve-RecoveryCapturePath -Path $SourceRoot
    $resolvedRepository = Resolve-RecoveryCapturePath -Path $RepositoryPath
    if (-not (Test-Path -LiteralPath $resolvedSource -PathType Container)) {
        throw "Explicit capture source root was not found: $resolvedSource"
    }
    if (-not (Test-Path -LiteralPath $resolvedRepository -PathType Container)) {
        throw "Explicit repository path was not found: $resolvedRepository"
    }
    if ($resolvedSource.Equals(
            $resolvedRepository,
            [StringComparison]::OrdinalIgnoreCase
        ) -or
            (Test-RecoveryCapturePathWithin `
                -Path $resolvedSource `
                -Directory $resolvedRepository) -or
            (Test-RecoveryCapturePathWithin `
                -Path $resolvedRepository `
                -Directory $resolvedSource)) {
        throw 'Capture source and repository must be independent paths.'
    }
    $repositories = @(Find-RecoveryImageRepository `
            -SearchRoot $resolvedRepository)
    if ($repositories.Count -ne 1 -or
            $repositories[0].State -ne 'Available') {
        throw 'The explicit repository marker is missing, ambiguous, or unavailable.'
    }
    if (-not ([string]$repositories[0].RepositoryId).Equals(
            $RepositoryId.ToString(),
            [StringComparison]::OrdinalIgnoreCase
        )) {
        throw 'The explicit repository identity does not match its marker.'
    }
    $systemHive = Join-Path $resolvedSource 'Windows/System32/Config/SYSTEM'
    if (-not (Test-Path -LiteralPath $systemHive -PathType Leaf)) {
        throw 'The explicitly selected source does not contain an offline Windows SYSTEM hive.'
    }

    $generalizationDeclaration = $null
    if ($CaptureType -eq 'GeneralizedDeployment') {
        if (-not $ConfirmGeneralized) {
            throw 'GeneralizedDeployment requires an affirmative technician generalization declaration.'
        }
        if ($ConflictingGeneralizationEvidence -and
                -not $OverrideConflictingGeneralizationEvidence) {
            throw 'Conflicting generalization evidence requires an explicit override.'
        }
        $generalizationDeclaration = [pscustomobject][ordered]@{
            DeclaredByTechnician = $true
            DeclaredAtUtc = Get-RecoveryUtcNow
            ConflictingEvidenceOverride = [bool]$OverrideConflictingGeneralizationEvidence
        }
    }
    elseif ($ConfirmGeneralized -or
            $ConflictingGeneralizationEvidence -or
            $OverrideConflictingGeneralizationEvidence) {
        throw 'Generalization declarations apply only to GeneralizedDeployment captures.'
    }

    if ($CaptureType -eq 'RecoverySnapshot') {
        if ([string]::IsNullOrWhiteSpace($SourceDiskStableId)) {
            throw 'RecoverySnapshot requires an explicit stable source disk identity.'
        }
        if ($null -eq $LayoutSnapshot) {
            throw 'RecoverySnapshot requires an explicit semantic layout snapshot.'
        }
        Assert-RecoveryCaptureLayoutSnapshot `
            -LayoutSnapshot $LayoutSnapshot `
            -SourceDiskStableId $SourceDiskStableId
    }
    elseif ($null -ne $LayoutSnapshot) {
        throw 'LayoutSnapshot is currently supported only for RecoverySnapshot.'
    }

    $format = 'WIM'
    $imageFileName = 'windows.wim'
    $formatStrategy = 'SingleWim'
    if ($RepositoryMaximumFileBytes -gt 0 -and
            $SourceSizeBytes -gt $RepositoryMaximumFileBytes) {
        $format = 'SplitWIM'
        $imageFileName = 'windows.swm'
        $formatStrategy = 'SplitForAdvertisedFileLimit'
    }

    $stagingPath = Join-Path `
        (Join-Path $resolvedRepository '.staging') `
        $OperationId.ToString()
    if (Test-Path -LiteralPath $stagingPath) {
        throw "Capture staging path already exists: $stagingPath"
    }
    $imagePath = Join-Path (Join-Path $stagingPath 'images') $imageFileName

    $physicalBinding = $null
    if ($DestinationDiskStableId -or $DestinationPartitionStableId) {
        if (-not $SourceDiskStableId -or -not $DestinationDiskStableId -or
                -not $DestinationPartitionStableId) {
            throw 'Capture requires explicit source disk and destination disk/partition stable identities.'
        }
        $physicalBinding = Get-RecoveryCaptureStorageBinding `
            -SourceRoot $resolvedSource -SourcePartitionStableId $SourcePartitionStableId `
            -SourceDiskStableId $SourceDiskStableId -SourceSizeBytes $SourceSizeBytes `
            -RepositoryPath $resolvedRepository -DestinationDiskStableId $DestinationDiskStableId `
            -DestinationPartitionStableId $DestinationPartitionStableId `
            -AllowVirtualFixture:$QualificationFixture
    }

    $parameters = @{
        CaptureType = $CaptureType
        ImageSetId = $ImageSetId
        FriendlyName = $FriendlyName
        Compression = $Compression
        Source = [pscustomobject][ordered]@{
            RootPath = $resolvedSource
            PartitionStableId = $SourcePartitionStableId
            DiskStableId = $SourceDiskStableId
            SizeBytes = $SourceSizeBytes
            SystemHivePath = $systemHive
        }
        Repository = [pscustomobject][ordered]@{
            RepositoryId = $RepositoryId
            RepositoryPath = $resolvedRepository
            MaximumFileBytes = $(if ($RepositoryMaximumFileBytes -eq 0) {
                    $null
                }
                else {
                    $RepositoryMaximumFileBytes
                })
        }
        Output = [pscustomobject][ordered]@{
            StagingPath = $stagingPath
            ImagePath = $imagePath
            Format = $format
            FormatStrategy = $formatStrategy
        }
        LayoutSnapshot = $LayoutSnapshot
        GeneralizationDeclaration = $generalizationDeclaration
        VerificationRequired = $true
        PublishAfterVerification = $false
        PhysicalBinding = $physicalBinding
    }
    $mutations = @(
        [pscustomobject][ordered]@{
            Sequence = 1
            Action = 'CreateImageSetStagingDirectory'
            Details = 'Create operation-owned staging, journal, disk-backed scratch and persistent DISM diagnostics.'
            Source = $null
            Target = $stagingPath
        }
        [pscustomobject][ordered]@{
            Sequence = 2
            Action = if ($format -eq 'SplitWIM') {
                'CaptureSourceVolumeToSplitWim'
            }
            else {
                'CaptureSourceVolumeToWim'
            }
            Source = $resolvedSource
            Target = $imagePath
        }
        [pscustomobject][ordered]@{
            Sequence = 3
            Action = 'WriteUnverifiedImageSetMetadata'
            Source = $imagePath
            Target = $stagingPath
        }
    )

    return New-RecoveryOperationPlan `
        -OperationId $OperationId `
        -OperationType 'CaptureOfflineWindows' `
        -IsMutating $true `
        -ProviderId $ProviderId `
        -Parameters $parameters `
        -PlannedMutations $mutations `
        -Warnings @(
            'This planning function does not execute capture; execution is a separate guarded service.'
            'The staged Image Set must be verified by a separate operation before publication.'
        )
}


function New-RecoveryCaptureVerificationPlan {
    <#
    .SYNOPSIS
    Creates a separate read-only verification plan for a capture plan.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$CapturePlan,

        [Guid]$OperationId = [Guid]::NewGuid()
    )

    if ($CapturePlan.SchemaId -ne 'winpe-recovery.operation-plan' -or
            $CapturePlan.SchemaVersion -ne '1.0' -or
            $CapturePlan.OperationType -ne 'CaptureOfflineWindows' -or
            -not $CapturePlan.IsMutating) {
        throw 'CapturePlan is not a supported offline capture plan.'
    }
    if ($OperationId -eq [Guid]::Empty) {
        throw 'Verification operation identity must be a non-empty UUID.'
    }

    return New-RecoveryOperationPlan `
        -OperationId $OperationId `
        -OperationType 'VerifyCapturedImageSet' `
        -IsMutating $false `
        -ProviderId $CapturePlan.ProviderId `
        -Parameters @{
            CaptureOperationId = $CapturePlan.OperationId
            CapturePlanFingerprint = Get-RecoveryOperationPlanFingerprint `
                -OperationPlan $CapturePlan
            CaptureType = $CapturePlan.Parameters.CaptureType
            ImageSetId = $CapturePlan.Parameters.ImageSetId
            RepositoryId = $CapturePlan.Parameters.Repository.RepositoryId
            RepositoryPath = $CapturePlan.Parameters.Repository.RepositoryPath
            StagingPath = $CapturePlan.Parameters.Output.StagingPath
            ImagePath = $CapturePlan.Parameters.Output.ImagePath
            Format = $CapturePlan.Parameters.Output.Format
            ExpectedImageIndex = 1
            ExpectedSourcePartitionStableId = `
                $CapturePlan.Parameters.Source.PartitionStableId
            ExpectedSourceSizeBytes = $CapturePlan.Parameters.Source.SizeBytes
            PublishOnSuccess = $false
        } `
        -Warnings @(
            'This planning function does not verify content; verification is a separate read-only service.'
            'A successful verification result does not publish the staged Image Set.'
        )
}


Export-ModuleMember -Function @(
    'Get-RecoveryCaptureStorageBinding'
    'New-RecoveryOfflineCapturePlan'
    'New-RecoveryCaptureVerificationPlan'
)
