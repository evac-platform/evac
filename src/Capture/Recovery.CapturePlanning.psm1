#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$srcRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $srcRoot 'Core/Operations/Recovery.Core.psd1') `
    -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Repositories/Recovery.Repositories.psd1') `
    -ErrorAction Stop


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
        [Parameter(Mandatory)][string]$Kind
    )

    if ([string]::IsNullOrWhiteSpace($Identity) -or
            $Identity -match '^\d+$' -or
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

        [ValidateSet('Balanced')]
        [string]$Compression = 'Balanced',

        [UInt64]$RepositoryMaximumFileBytes = 0,

        [object]$LayoutSnapshot,

        [switch]$ConfirmGeneralized,

        [switch]$ConflictingGeneralizationEvidence,

        [switch]$OverrideConflictingGeneralizationEvidence,

        [Guid]$OperationId = [Guid]::NewGuid(),

        [Guid]$ImageSetId = [Guid]::NewGuid()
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
            -Kind 'SourceDiskStableId'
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
            DeclaredAtUtc = [DateTime]::UtcNow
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
    }
    $mutations = @(
        [pscustomobject][ordered]@{
            Sequence = 1
            Action = 'CreateImageSetStagingDirectory'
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
    'New-RecoveryOfflineCapturePlan'
    'New-RecoveryCaptureVerificationPlan'
)
