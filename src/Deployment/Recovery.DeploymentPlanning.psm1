#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$srcRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $srcRoot 'Core/Operations/Recovery.Core.psd1') `
    -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Restore/Recovery.RestoreInspection.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Storage/Recovery.Storage.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Repositories/Recovery.Repositories.psd1') `
    -ErrorAction Stop


function Resolve-RecoveryDeploymentPath {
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


function Test-RecoveryDeploymentPathWithin {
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


function Assert-RecoveryDeploymentStableIdentity {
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


function Get-RecoveryDeploymentProperty {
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


function Assert-RecoveryDeploymentLayoutSnapshot {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$LayoutSnapshot,
        [Parameter(Mandatory)][string]$TargetDiskStableId,
        [Parameter(Mandatory)][string]$WindowsPartitionStableId,
        [Parameter(Mandatory)][string]$SystemPartitionStableId
    )

    $snapshotDiskId = [string](Get-RecoveryDeploymentProperty `
        -InputObject $LayoutSnapshot `
        -Name 'DiskStableId')
    $partitionStyle = [string](Get-RecoveryDeploymentProperty `
        -InputObject $LayoutSnapshot `
        -Name 'PartitionStyle')
    $bootMode = [string](Get-RecoveryDeploymentProperty `
        -InputObject $LayoutSnapshot `
        -Name 'BootMode')
    $partitions = @(Get-RecoveryDeploymentProperty `
        -InputObject $LayoutSnapshot `
        -Name 'Partitions')
    if (-not $snapshotDiskId.Equals(
            $TargetDiskStableId,
            [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Target layout must bind the explicitly selected stable disk identity.'
    }
    if ($partitionStyle -ne 'GPT' -or $bootMode -ne 'UEFI') {
        throw 'Existing-layout deployment currently requires a GPT/UEFI target.'
    }
    foreach ($required in @(
            @{ Id = $WindowsPartitionStableId; Role = 'Windows' }
            @{ Id = $SystemPartitionStableId; Role = 'System' }
        )) {
        $matching = @($partitions | Where-Object {
                ([string](Get-RecoveryDeploymentProperty `
                        -InputObject $_ `
                        -Name 'PartitionStableId')).Equals(
                    $required.Id,
                    [StringComparison]::OrdinalIgnoreCase
                ) -and
                ([string](Get-RecoveryDeploymentProperty `
                        -InputObject $_ `
                        -Name 'Role')) -eq $required.Role
            })
        if ($matching.Count -ne 1) {
            throw "Target layout must contain one $($required.Role) partition with the selected stable identity."
        }
    }
}


function Read-RecoveryDeploymentJson {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][string]$LiteralPath
    )

    try {
        return Get-Content -LiteralPath $LiteralPath -Raw -ErrorAction Stop |
            ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        throw "Deployment source document is unreadable: $LiteralPath. $($_.Exception.Message)"
    }
}


function Get-RecoveryDeploymentSha256 {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][string]$LiteralPath
    )

    $stream = $null
    $algorithm = $null
    try {
        $stream = [System.IO.File]::OpenRead($LiteralPath)
        $algorithm = [Security.Cryptography.SHA256]::Create()
        return ([BitConverter]::ToString(
                $algorithm.ComputeHash($stream)
            )).Replace('-', '').ToLowerInvariant()
    }
    finally {
        if ($algorithm) { $algorithm.Dispose() }
        if ($stream) { $stream.Dispose() }
    }
}


function New-RecoveryOfflineImageApplicationPlan {
    <#
    .SYNOPSIS
    Creates a non-executing plan to apply one generalized image.

    .DESCRIPTION
    Binds one verified Image Set image index to explicit repository, disk,
    Windows-partition, and EFI-system-partition stable identities. The plan
    targets an existing GPT/UEFI layout only. It never partitions, formats,
    applies an image, or writes boot files.
    #>
    [CmdletBinding()]
    param (
        [ValidateSet('Deployment','Restore')][string]$Workflow = 'Deployment',
        [Parameter(Mandatory)][Guid]$RepositoryId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$RepositoryPath,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$RepositoryDiskStableId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$RepositoryPartitionStableId,
        [Parameter(Mandatory)][Guid]$ImageSetId,
        [Parameter(Mandatory)][ValidateRange(1, [int]::MaxValue)][int]$ImageIndex,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$TargetDiskStableId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$TargetWindowsPartitionStableId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$TargetWindowsRoot,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$TargetSystemPartitionStableId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$TargetSystemRoot,
        [Parameter(Mandatory)][ValidateRange(1, [UInt64]::MaxValue)][UInt64]$TargetDiskSizeBytes,
        [Parameter(Mandatory)][ValidateRange(1, [UInt64]::MaxValue)][UInt64]$TargetWindowsPartitionSizeBytes,
        [Parameter(Mandatory)][object]$TargetLayoutSnapshot,
        [Parameter(Mandatory)][ValidatePattern('^[a-z0-9][a-z0-9.-]+$')][string]$ProviderId,
        [switch]$AcknowledgeExistingWindowsReplacement,
        [Guid]$VerificationAttemptId = [Guid]::Empty,
        [Guid]$OperationId = [Guid]::NewGuid()
    )

    $identityInventory = $null
    foreach ($identity in @(
            @{ Value = $RepositoryDiskStableId; Kind = 'RepositoryDiskStableId' }
            @{ Value = $RepositoryPartitionStableId; Kind = 'RepositoryPartitionStableId' }
            @{ Value = $TargetDiskStableId; Kind = 'TargetDiskStableId' }
            @{ Value = $TargetWindowsPartitionStableId; Kind = 'TargetWindowsPartitionStableId' }
            @{ Value = $TargetSystemPartitionStableId; Kind = 'TargetSystemPartitionStableId' }
        )) {
        if ($identity.Kind -like '*DiskStableId' -and $identity.Value -match '^\d+$' -and $null -eq $identityInventory) {
            $identityInventory = Get-RecoveryStorageInventory
        }
        Assert-RecoveryDeploymentStableIdentity `
            -Identity $identity.Value `
            -Kind $identity.Kind -Inventory $identityInventory
    }
    if ($RepositoryId -eq [Guid]::Empty -or
            $ImageSetId -eq [Guid]::Empty -or
            $OperationId -eq [Guid]::Empty) {
        throw 'Repository, Image Set, and operation identities must be non-empty UUIDs.'
    }
    if ($TargetWindowsPartitionStableId.Equals(
            $TargetSystemPartitionStableId,
            [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Windows and EFI system partitions must have distinct stable identities.'
    }
    if ($RepositoryPartitionStableId.Equals(
            $TargetWindowsPartitionStableId,
            [StringComparison]::OrdinalIgnoreCase) -or
            $RepositoryPartitionStableId.Equals(
                $TargetSystemPartitionStableId,
                [StringComparison]::OrdinalIgnoreCase)) {
        throw 'The repository partition cannot be a deployment target partition.'
    }
    Assert-RecoveryDeploymentLayoutSnapshot `
        -LayoutSnapshot $TargetLayoutSnapshot `
        -TargetDiskStableId $TargetDiskStableId `
        -WindowsPartitionStableId $TargetWindowsPartitionStableId `
        -SystemPartitionStableId $TargetSystemPartitionStableId

    $resolvedRepository = Resolve-RecoveryDeploymentPath -Path $RepositoryPath
    $resolvedWindowsRoot = Resolve-RecoveryDeploymentPath -Path $TargetWindowsRoot
    $resolvedSystemRoot = Resolve-RecoveryDeploymentPath -Path $TargetSystemRoot
    foreach ($path in @($resolvedRepository, $resolvedWindowsRoot,
            $resolvedSystemRoot)) {
        if (-not (Test-Path -LiteralPath $path -PathType Container)) {
            throw "Explicit deployment path was not found: $path"
        }
    }
    if ($resolvedWindowsRoot.Equals(
            $resolvedSystemRoot,
            [StringComparison]::OrdinalIgnoreCase) -or
            (Test-RecoveryDeploymentPathWithin `
                -Path $resolvedWindowsRoot `
                -Directory $resolvedSystemRoot) -or
            (Test-RecoveryDeploymentPathWithin `
                -Path $resolvedSystemRoot `
                -Directory $resolvedWindowsRoot)) {
        throw 'Windows and EFI system roots must be independent paths.'
    }
    foreach ($targetRoot in @($resolvedWindowsRoot, $resolvedSystemRoot)) {
        if ($targetRoot.Equals(
                $resolvedRepository,
                [StringComparison]::OrdinalIgnoreCase) -or
                (Test-RecoveryDeploymentPathWithin `
                    -Path $targetRoot `
                    -Directory $resolvedRepository) -or
                (Test-RecoveryDeploymentPathWithin `
                    -Path $resolvedRepository `
                    -Directory $targetRoot)) {
            throw 'Repository and deployment target paths must be independent.'
        }
    }

    $repositories = @(Find-RecoveryImageRepository `
            -SearchRoot $resolvedRepository)
    if ($repositories.Count -ne 1 -or
            $repositories[0].State -ne 'Available') {
        throw 'The explicit repository marker is missing, ambiguous, or unavailable.'
    }
    if (-not ([string]$repositories[0].RepositoryId).Equals(
            $RepositoryId.ToString(),
            [StringComparison]::OrdinalIgnoreCase)) {
        throw 'The explicit repository identity does not match its marker.'
    }

    $catalog = Get-RecoveryImageCatalog -RepositoryPath $resolvedRepository
    $selected = @($catalog.Entries | Where-Object {
            ([string]$_.ImageSetId).Equals(
                $ImageSetId.ToString(),
                [StringComparison]::OrdinalIgnoreCase
            )
        })
    if ($selected.Count -ne 1 -or $selected[0].State -ne 'Available') {
        throw 'The explicitly selected Image Set is absent or unavailable.'
    }
    $expectedCaptureType = if ($Workflow -eq 'Restore') { 'WindowsVolumeCapture' } else { 'GeneralizedDeployment' }
    if ($selected[0].CaptureType -ne $expectedCaptureType) {
        throw "Offline $Workflow accepts only a $expectedCaptureType Image Set."
    }
    $restoreSource = $null
    $restoreRequirements = $null
    if ($Workflow -eq 'Restore') {
        if ($AcknowledgeExistingWindowsReplacement) { throw 'Volume restore never clears or replaces existing data.' }
        $restoreSource = Get-RecoveryWindowsVolumeRestoreSource -RepositoryId $RepositoryId -RepositoryPath $resolvedRepository -ImageSetId $ImageSetId -VerificationAttemptId $VerificationAttemptId
        $restoreRequirements = Get-RecoveryVolumeRestoreRequirements -ImagePath $restoreSource.ImagePath -ProviderId $ProviderId -VerificationAttemptId $VerificationAttemptId
    }

    $imageSetPath = Resolve-RecoveryDeploymentPath -Path $selected[0].Path
    $manifestPath = Join-Path $imageSetPath 'manifest.json'
    $checksumsPath = Join-Path $imageSetPath 'checksums.json'
    $manifest = Read-RecoveryDeploymentJson -LiteralPath $manifestPath
    $checksums = Read-RecoveryDeploymentJson -LiteralPath $checksumsPath
    $images = @($manifest.Images | Where-Object {
            [int]$_.ImageIndex -eq $ImageIndex
        })
    if ($images.Count -ne 1) {
        throw "Image index $ImageIndex is absent or ambiguous in the selected Image Set."
    }
    $image = $images[0]
    $checksumRecords = @($checksums.Files | Where-Object {
            ([string]$_.Path).Equals(
                [string]$image.Path,
                [StringComparison]::OrdinalIgnoreCase
            )
        })
    if ($checksumRecords.Count -ne 1) {
        throw 'The selected image has no unique recorded checksum.'
    }
    $imagePath = Resolve-RecoveryDeploymentPath `
        -Path (Join-Path $imageSetPath ([string]$image.Path))
    if (-not (Test-RecoveryDeploymentPathWithin `
            -Path $imagePath `
            -Directory $imageSetPath)) {
        throw 'The selected image path escapes its Image Set directory.'
    }

    $existingWindows = Test-Path -LiteralPath (
        Join-Path $resolvedWindowsRoot 'Windows/System32/Config/SYSTEM'
    ) -PathType Leaf
    if ($existingWindows -and -not $AcknowledgeExistingWindowsReplacement) {
        throw 'Replacing an existing Windows installation requires explicit acknowledgement.'
    }

    $samePhysicalDisk = $RepositoryDiskStableId.Equals(
        $TargetDiskStableId,
        [StringComparison]::OrdinalIgnoreCase
    )
    $warnings = New-Object System.Collections.Generic.List[string]
    $warnings.Add('Execution requires the selected Windows root to remain empty; this plan never clears or formats it.')
    $warnings.Add('A separate offline deployment verification operation is required.')
    if ($samePhysicalDisk) {
        $warnings.Add('The repository and deployment targets are on the same physical disk.')
    }
    if ($existingWindows) {
        $warnings.Add('The selected Windows partition contains an installation that will be replaced.')
    }

    $operationType = if ($Workflow -eq 'Restore') { 'RestoreOfflineWindows' } else { 'DeployOfflineWindows' }
    $evidenceAction = if ($Workflow -eq 'Restore') { 'WriteRestoreEvidenceMarker' } else { 'WriteDeploymentEvidenceMarker' }
    $evidenceRelativePath = if ($Workflow -eq 'Restore') { 'RecoveryPlatform/restore-evidence.json' } else { 'RecoveryPlatform/deployment-evidence.json' }
    $requiredConfirmation = if ($Workflow -eq 'Restore') { "RESTORE $($TargetDiskStableId)" } else { "DEPLOY $($TargetDiskStableId)" }
    $parameters = @{
        RequiredConfirmation = $requiredConfirmation
        Source = [pscustomobject][ordered]@{
            RepositoryId = $RepositoryId
            RepositoryPath = $resolvedRepository
            RepositoryDiskStableId = $RepositoryDiskStableId
            RepositoryPartitionStableId = $RepositoryPartitionStableId
            ImageSetId = $ImageSetId
            ImageSetPath = $imageSetPath
            CaptureType = [string]$manifest.CaptureType
            ImagePath = $imagePath
            ImageIndex = $ImageIndex
            Format = [string]$image.Format
            SizeBytes = [UInt64]$checksumRecords[0].SizeBytes
            Sha256 = [string]$checksumRecords[0].Sha256
            ManifestSha256 = Get-RecoveryDeploymentSha256 `
                -LiteralPath $manifestPath
        }
        Target = [pscustomobject][ordered]@{
            DiskStableId = $TargetDiskStableId
            DiskSizeBytes = $TargetDiskSizeBytes
            PartitionStyle = 'GPT'
            BootMode = 'UEFI'
            WindowsPartitionStableId = $TargetWindowsPartitionStableId
            WindowsPartitionSizeBytes = $TargetWindowsPartitionSizeBytes
            WindowsRoot = $resolvedWindowsRoot
            SystemPartitionStableId = $TargetSystemPartitionStableId
            SystemRoot = $resolvedSystemRoot
            ExistingWindowsDetected = $existingWindows
            ExistingWindowsReplacementAcknowledged = `
                [bool]$AcknowledgeExistingWindowsReplacement
            LayoutSnapshot = $TargetLayoutSnapshot
        }
        RepartitionDisk = $false
        FormatPartitions = $false
        VerificationRequired = $true
        Evidence = [pscustomobject][ordered]@{
            RelativePath = $evidenceRelativePath
        }
    }
    if ($Workflow -eq 'Restore') {
        $parameters.Restore = [pscustomobject]@{
            VerificationAttemptId = $VerificationAttemptId
            MetadataSha256 = $restoreSource.MetadataSha256
            NativeImageSizeBytes = $restoreRequirements.NativeImageSizeBytes
            RequiredFreeBytes = $restoreRequirements.RequiredFreeBytes
            Scope = 'WindowsVolumeOnly'
            WorkRoot = Join-Path (Join-Path (Split-Path -Parent $resolvedRepository) 'RecoveryRestore') $OperationId.ToString()
        }
        Assert-RecoveryVolumeRestoreTarget -Target $parameters.Target -Source $parameters.Source -RequiredFreeBytes $restoreRequirements.RequiredFreeBytes
        $warnings.Add('Windows volume only: original EFI/MSR/WinRE contents are not backed up or restored.')
        $warnings.Add('Restore refuses existing target data; only a prepared empty NTFS Windows partition is supported.')
    }
    $mutations = @(
        [pscustomobject][ordered]@{
            Sequence = 1
            Action = 'ApplyImageToExistingWindowsPartition'
            Source = $imagePath
            Target = $resolvedWindowsRoot
            TargetDiskStableId = $TargetDiskStableId
            TargetPartitionStableId = $TargetWindowsPartitionStableId
        }
        [pscustomobject][ordered]@{
            Sequence = 2
            Action = 'CreateOrReplaceUefiBootFiles'
            Source = $resolvedWindowsRoot
            Target = $resolvedSystemRoot
            TargetDiskStableId = $TargetDiskStableId
            TargetPartitionStableId = $TargetSystemPartitionStableId
        }
        [pscustomobject][ordered]@{
            Sequence = 3
            Action = $evidenceAction
            Source = $imagePath
            Target = Join-Path $resolvedWindowsRoot $evidenceRelativePath
            TargetDiskStableId = $TargetDiskStableId
            TargetPartitionStableId = $TargetWindowsPartitionStableId
        }
    )

    if ($Workflow -eq 'Restore') {
        $mutations[0] | Add-Member -NotePropertyName DiagnosticRoot -NotePropertyValue $parameters.Restore.WorkRoot
    }
    return New-RecoveryOperationPlan `
        -OperationId $OperationId `
        -OperationType $operationType `
        -IsMutating $true `
        -ProviderId $ProviderId `
        -Parameters $parameters `
        -PlannedMutations $mutations `
        -Warnings $warnings.ToArray()
}


function New-RecoveryOfflineImageApplicationVerificationPlan {
    <#
    .SYNOPSIS
    Creates a separate read-only verification plan for a deployment plan.
    #>
    [CmdletBinding()]
    param (
        [ValidateSet('Deployment','Restore')][string]$Workflow = 'Deployment',
        [Parameter(Mandatory)][object]$DeploymentPlan,
        [Guid]$OperationId = [Guid]::NewGuid()
    )

    if ($DeploymentPlan.SchemaId -ne 'winpe-recovery.operation-plan' -or
            $DeploymentPlan.SchemaVersion -ne '1.0' -or
            $DeploymentPlan.OperationType -ne $(if ($Workflow -eq 'Restore') { 'RestoreOfflineWindows' } else { 'DeployOfflineWindows' }) -or
            -not $DeploymentPlan.IsMutating) {
        throw 'DeploymentPlan is not a supported offline deployment plan.'
    }
    if ($OperationId -eq [Guid]::Empty) {
        throw 'Verification operation identity must be a non-empty UUID.'
    }

    return New-RecoveryOperationPlan `
        -OperationId $OperationId `
        -OperationType $(if ($Workflow -eq 'Restore') { 'VerifyOfflineVolumeRestore' } else { 'VerifyOfflineDeployment' }) `
        -IsMutating $false `
        -ProviderId $DeploymentPlan.ProviderId `
        -Parameters @{
            DeploymentOperationId = $DeploymentPlan.OperationId
            ExpectedImageSetId = $DeploymentPlan.Parameters.Source.ImageSetId
            ExpectedImageSha256 = $DeploymentPlan.Parameters.Source.Sha256
            ExpectedImageIndex = $DeploymentPlan.Parameters.Source.ImageIndex
            ExpectedManifestSha256 = `
                $DeploymentPlan.Parameters.Source.ManifestSha256
            TargetDiskStableId = $DeploymentPlan.Parameters.Target.DiskStableId
            TargetDiskSizeBytes = $DeploymentPlan.Parameters.Target.DiskSizeBytes
            TargetWindowsPartitionStableId = `
                $DeploymentPlan.Parameters.Target.WindowsPartitionStableId
            TargetWindowsPartitionSizeBytes = `
                $DeploymentPlan.Parameters.Target.WindowsPartitionSizeBytes
            TargetSystemPartitionStableId = `
                $DeploymentPlan.Parameters.Target.SystemPartitionStableId
            WindowsRoot = $DeploymentPlan.Parameters.Target.WindowsRoot
            SystemRoot = $DeploymentPlan.Parameters.Target.SystemRoot
            EvidencePath = Join-Path `
                $DeploymentPlan.Parameters.Target.WindowsRoot `
                $DeploymentPlan.Parameters.Evidence.RelativePath
            DeploymentPlanFingerprint = Get-RecoveryOperationPlanFingerprint `
                -OperationPlan $DeploymentPlan
            Checks = @(
                'StableTargetIdentity'
                'AppliedImageMetadata'
                'WindowsFilesystem'
                'OfflineRegistryAndOperatingSystem'
                'UefiBootFilesAndBcd'
                'BootCriticalDrivers'
            )
            SuccessAssertion = if ($Workflow -eq 'Restore') { 'OfflineVolumeRestoreVerification: Passed' } else { 'OfflineDeploymentVerification: Passed' }
        } `
        -Warnings @(
            'Verification is structural and does not execute or boot Windows.'
            'Offline verification does not claim that Windows booted.'
        )
}



function New-RecoveryOfflineDeploymentPlan {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][Guid]$RepositoryId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$RepositoryPath,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$RepositoryDiskStableId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$RepositoryPartitionStableId,
        [Parameter(Mandatory)][Guid]$ImageSetId,
        [Parameter(Mandatory)][ValidateRange(1, [int]::MaxValue)][int]$ImageIndex,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$TargetDiskStableId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$TargetWindowsPartitionStableId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$TargetWindowsRoot,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$TargetSystemPartitionStableId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$TargetSystemRoot,
        [Parameter(Mandatory)][ValidateRange(1, [UInt64]::MaxValue)][UInt64]$TargetDiskSizeBytes,
        [Parameter(Mandatory)][ValidateRange(1, [UInt64]::MaxValue)][UInt64]$TargetWindowsPartitionSizeBytes,
        [Parameter(Mandatory)][object]$TargetLayoutSnapshot,
        [Parameter(Mandatory)][ValidatePattern('^[a-z0-9][a-z0-9.-]+$')][string]$ProviderId,
        [switch]$AcknowledgeExistingWindowsReplacement,
        [Guid]$OperationId = [Guid]::NewGuid()
    )

    New-RecoveryOfflineImageApplicationPlan @PSBoundParameters -Workflow Deployment
}

function New-RecoveryOfflineVolumeRestorePlan {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][Guid]$RepositoryId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$RepositoryPath,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$RepositoryDiskStableId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$RepositoryPartitionStableId,
        [Parameter(Mandatory)][Guid]$ImageSetId,
        [Parameter(Mandatory)][ValidateRange(1, [int]::MaxValue)][int]$ImageIndex,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$TargetDiskStableId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$TargetWindowsPartitionStableId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$TargetWindowsRoot,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$TargetSystemPartitionStableId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$TargetSystemRoot,
        [Parameter(Mandatory)][ValidateRange(1, [UInt64]::MaxValue)][UInt64]$TargetDiskSizeBytes,
        [Parameter(Mandatory)][ValidateRange(1, [UInt64]::MaxValue)][UInt64]$TargetWindowsPartitionSizeBytes,
        [Parameter(Mandatory)][object]$TargetLayoutSnapshot,
        [Parameter(Mandatory)][ValidatePattern('^[a-z0-9][a-z0-9.-]+$')][string]$ProviderId,
        [switch]$AcknowledgeExistingWindowsReplacement,
        [Guid]$VerificationAttemptId = [Guid]::Empty,
        [Guid]$OperationId = [Guid]::NewGuid()
    )

    New-RecoveryOfflineImageApplicationPlan @PSBoundParameters -Workflow Restore
}

function New-RecoveryOfflineDeploymentVerificationPlan {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$DeploymentPlan,
        [Guid]$OperationId = [Guid]::NewGuid()
    )

    New-RecoveryOfflineImageApplicationVerificationPlan @PSBoundParameters -Workflow Deployment
}

function New-RecoveryOfflineVolumeRestoreVerificationPlan {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$DeploymentPlan,
        [Guid]$OperationId = [Guid]::NewGuid()
    )

    New-RecoveryOfflineImageApplicationVerificationPlan @PSBoundParameters -Workflow Restore
}
Export-ModuleMember -Function @(
    'New-RecoveryOfflineDeploymentPlan'
    'New-RecoveryOfflineDeploymentVerificationPlan'
    'New-RecoveryOfflineVolumeRestorePlan'
    'New-RecoveryOfflineVolumeRestoreVerificationPlan'
)
