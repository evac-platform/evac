#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$srcRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $srcRoot 'Restore/Recovery.RestoreInspection.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Core/Progress/Recovery.Progress.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Core/Time/Recovery.Time.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Core/Operations/Recovery.Core.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Core/Confirmation/Recovery.Confirmation.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Core/Journaling/Recovery.Journaling.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Storage/Recovery.Storage.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Repositories/Recovery.Repositories.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Imaging/Engine/Recovery.Imaging.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Deployment/Recovery.DeploymentPlanning.psd1') -ErrorAction Stop

function Get-RecoveryDeploymentExecutionSha256 {
    param ([Parameter(Mandatory)][string]$LiteralPath)
    return Get-RecoveryFileSha256 -LiteralPath $LiteralPath -Activity 'Revalidating image application source'
}

function Test-RecoveryDeploymentAccessPath {
    param (
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][object]$Partition,
        [switch]$AllowDescendant
    )
    $resolvedRoot = [IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    foreach ($accessPath in @($Partition.AccessPaths)) {
        if ([string]::IsNullOrWhiteSpace([string]$accessPath)) { continue }
        try {
            $resolvedAccess = [IO.Path]::GetFullPath(
                [string]$accessPath).TrimEnd('\', '/')
            if ($resolvedRoot.Equals(
                    $resolvedAccess,
                    [StringComparison]::OrdinalIgnoreCase) -or
                    ($AllowDescendant -and $resolvedRoot.StartsWith(
                        $resolvedAccess + [IO.Path]::DirectorySeparatorChar,
                        [StringComparison]::OrdinalIgnoreCase))) {
                return $true
            }
        }
        catch { continue }
    }
    return $false
}

function Assert-RecoveryDeploymentSafeTargetState {
    param (
        [Parameter(Mandatory)][object]$Disk,
        [Parameter(Mandatory)][object]$WindowsPartition,
        [Parameter(Mandatory)][object]$SystemPartition
    )

    foreach ($target in @(
            @{ Object=$Disk; Kind='target disk' }
            @{ Object=$WindowsPartition; Kind='Windows partition' }
            @{ Object=$SystemPartition; Kind='EFI system partition' }
        )) {
        $addressable = $target.Object.PSObject.Properties[
            'AddressableForMutation']
        if ($null -eq $addressable -or
                $addressable.Value -isnot [bool] -or
                -not [bool]$addressable.Value) {
            throw "The $($target.Kind) is not explicitly addressable for mutation."
        }
        foreach ($name in @('IsBoot','IsSystem','IsReadOnly','IsOffline')) {
            $property = $target.Object.PSObject.Properties[$name]
            if ($null -eq $property -or $property.Value -isnot [bool]) {
                throw "The $($target.Kind) safety state is unknown: $name."
            }
            if ([bool]$property.Value) {
                throw "The $($target.Kind) is unsafe for deployment: $name is true."
            }
        }
    }
    if ([string]$SystemPartition.PartitionRole -ne 'EfiSystem') {
        throw 'The selected system partition is not an EFI system partition.'
    }
    if ([string]$WindowsPartition.PartitionRole -notin @(
            'BasicData', 'DataOrUnknown')) {
        throw 'The selected Windows partition is not a supported data partition.'
    }
}

function Assert-RecoveryDeploymentExecutionPlan {
    param ([Parameter(Mandatory)][object]$Plan, [ValidateSet('Deployment','Restore')][string]$Workflow = 'Deployment')
    if ($Plan.SchemaId -ne 'winpe-recovery.operation-plan' -or
            $Plan.SchemaVersion -ne '1.0' -or
            $Plan.OperationType -ne $(if ($Workflow -eq 'Restore') { 'RestoreOfflineWindows' } else { 'DeployOfflineWindows' }) -or
            -not $Plan.IsMutating -or
            @($Plan.PlannedMutations).Count -ne 3 -or
            $Plan.PlannedMutations[0].Action -ne 'ApplyImageToExistingWindowsPartition' -or
            $Plan.PlannedMutations[1].Action -ne 'CreateOrReplaceUefiBootFiles' -or
            $Plan.PlannedMutations[2].Action -ne $(if ($Workflow -eq 'Restore') { 'WriteRestoreEvidenceMarker' } else { 'WriteDeploymentEvidenceMarker' })) {
        throw 'Deployment execution requires a supported three-stage existing-layout plan.'
    }
    if ($Plan.Parameters.RepartitionDisk -or $Plan.Parameters.FormatPartitions) {
        throw 'Existing-layout deployment cannot repartition or format storage.'
    }
    if ($Plan.Parameters.Target.ExistingWindowsDetected) {
        throw 'This executor cannot replace an existing Windows installation because no clearing mutation was planned.'
    }
    $expected = @(
        [pscustomobject]@{
            Source = [string]$Plan.Parameters.Source.ImagePath
            Target = [string]$Plan.Parameters.Target.WindowsRoot
            Partition = [string]$Plan.Parameters.Target.WindowsPartitionStableId
        }
        [pscustomobject]@{
            Source = [string]$Plan.Parameters.Target.WindowsRoot
            Target = [string]$Plan.Parameters.Target.SystemRoot
            Partition = [string]$Plan.Parameters.Target.SystemPartitionStableId
        }
        [pscustomobject]@{
            Source = [string]$Plan.Parameters.Source.ImagePath
            Target = Join-Path `
                $Plan.Parameters.Target.WindowsRoot `
                $Plan.Parameters.Evidence.RelativePath
            Partition = [string]$Plan.Parameters.Target.WindowsPartitionStableId
        }
    )
    for ($index = 0; $index -lt $expected.Count; $index++) {
        $mutation = $Plan.PlannedMutations[$index]
        if (-not ([string]$mutation.Source).Equals(
                $expected[$index].Source,
                [StringComparison]::OrdinalIgnoreCase) -or
                -not ([string]$mutation.Target).Equals(
                    $expected[$index].Target,
                    [StringComparison]::OrdinalIgnoreCase) -or
                -not ([string]$mutation.TargetDiskStableId).Equals(
                    [string]$Plan.Parameters.Target.DiskStableId,
                    [StringComparison]::OrdinalIgnoreCase) -or
                -not ([string]$mutation.TargetPartitionStableId).Equals(
                    $expected[$index].Partition,
                    [StringComparison]::OrdinalIgnoreCase)) {
            throw 'Displayed deployment mutations do not exactly match the bound execution parameters.'
        }
    }
}

function Assert-RecoveryDeploymentExecutionState {
    param ([Parameter(Mandatory)][object]$Plan)

    foreach ($path in @(
            [string]$Plan.Parameters.Source.RepositoryPath
            [string]$Plan.Parameters.Target.WindowsRoot
            [string]$Plan.Parameters.Target.SystemRoot
        )) {
        if (-not (Test-Path -LiteralPath $path -PathType Container)) {
            throw "An explicitly planned deployment path is no longer available: $path"
        }
        $pathItem = Get-Item -LiteralPath $path -Force -ErrorAction Stop
        if (($pathItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "An explicitly planned deployment root became a reparse point: $path"
        }
    }
    $repositories = @(Find-RecoveryImageRepository `
            -SearchRoot ([string]$Plan.Parameters.Source.RepositoryPath))
    if ($repositories.Count -ne 1 -or $repositories[0].State -ne 'Available' -or
            -not ([string]$repositories[0].RepositoryId).Equals(
                [string]$Plan.Parameters.Source.RepositoryId,
                [StringComparison]::OrdinalIgnoreCase)) {
        throw 'The explicit repository identity or state changed after simulation.'
    }
    $imagePath = [string]$Plan.Parameters.Source.ImagePath
    if (-not (Test-Path -LiteralPath $imagePath -PathType Leaf)) {
        throw 'The explicitly selected deployment image is no longer available.'
    }
    $imageItem = Get-Item -LiteralPath $imagePath -ErrorAction Stop
    if (($imageItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'The selected deployment image must not be a reparse point.'
    }
    if ([UInt64]$imageItem.Length -ne [UInt64]$Plan.Parameters.Source.SizeBytes -or
            (Get-RecoveryDeploymentExecutionSha256 $imagePath) -ne
                [string]$Plan.Parameters.Source.Sha256) {
        throw 'The selected image size or SHA-256 changed after simulation.'
    }
    $manifestPath = Join-Path $Plan.Parameters.Source.ImageSetPath 'manifest.json'
    if ((Get-RecoveryDeploymentExecutionSha256 $manifestPath) -ne
            [string]$Plan.Parameters.Source.ManifestSha256) {
        throw 'The selected Image Set manifest changed after simulation.'
    }
    if (@(Get-ChildItem -LiteralPath $Plan.Parameters.Target.WindowsRoot -Force).Count -ne 0) {
        throw 'The prepared Windows target is no longer empty.'
    }

    $inventory = Get-RecoveryStorageInventory
    $disks = @($inventory.Disks | Where-Object {
            -not [string]::IsNullOrWhiteSpace([string]$_.StableId) -and
            ([string]$_.StableId).Equals(
                [string]$Plan.Parameters.Target.DiskStableId,
                [StringComparison]::OrdinalIgnoreCase)
        })
    if ($disks.Count -ne 1 -or
            [UInt64]$disks[0].SizeBytes -ne [UInt64]$Plan.Parameters.Target.DiskSizeBytes -or
            [string]$disks[0].PartitionStyle -ne 'GPT') {
        throw 'The target disk stable identity or size changed after simulation.'
    }
    $repositoryDisks = @($inventory.Disks | Where-Object {
            -not [string]::IsNullOrWhiteSpace([string]$_.StableId) -and
            ([string]$_.StableId).Equals(
                [string]$Plan.Parameters.Source.RepositoryDiskStableId,
                [StringComparison]::OrdinalIgnoreCase)
        })
    if ($repositoryDisks.Count -ne 1) {
        throw 'The repository disk stable identity changed after simulation.'
    }
    $targetPartitions = @($inventory.Partitions | Where-Object {
            $_.DiskNumber -eq $disks[0].DiskNumber
        })
    $windows = @($targetPartitions | Where-Object {
            -not [string]::IsNullOrWhiteSpace([string]$_.StableId) -and
            ([string]$_.StableId).Equals(
                [string]$Plan.Parameters.Target.WindowsPartitionStableId,
                [StringComparison]::OrdinalIgnoreCase)
        })
    $system = @($targetPartitions | Where-Object {
            -not [string]::IsNullOrWhiteSpace([string]$_.StableId) -and
            ([string]$_.StableId).Equals(
                [string]$Plan.Parameters.Target.SystemPartitionStableId,
                [StringComparison]::OrdinalIgnoreCase)
        })
    $repositoryPartitions = @($inventory.Partitions | Where-Object {
            $_.DiskNumber -eq $repositoryDisks[0].DiskNumber -and
            -not [string]::IsNullOrWhiteSpace([string]$_.StableId) -and
            ([string]$_.StableId).Equals(
                [string]$Plan.Parameters.Source.RepositoryPartitionStableId,
                [StringComparison]::OrdinalIgnoreCase)
        })
    if ($windows.Count -ne 1 -or $system.Count -ne 1 -or
            $repositoryPartitions.Count -ne 1 -or
            [UInt64]$windows[0].SizeBytes -ne
                [UInt64]$Plan.Parameters.Target.WindowsPartitionSizeBytes) {
        throw 'A repository or target partition identity, parent disk, or Windows partition size changed after simulation.'
    }
    Assert-RecoveryDeploymentSafeTargetState `
        -Disk $disks[0] `
        -WindowsPartition $windows[0] `
        -SystemPartition $system[0]
    if (-not (Test-RecoveryDeploymentAccessPath `
                -Root $Plan.Parameters.Target.WindowsRoot `
                -Partition $windows[0]) -or
            -not (Test-RecoveryDeploymentAccessPath `
                -Root $Plan.Parameters.Target.SystemRoot `
                -Partition $system[0]) -or
            -not (Test-RecoveryDeploymentAccessPath `
                -Root $Plan.Parameters.Source.RepositoryPath `
                -Partition $repositoryPartitions[0] `
                -AllowDescendant)) {
        throw 'A deployment or repository path is not attached to its selected stable partition.'
    }
}

function Invoke-RecoveryUefiBootFileProvision {
    <# .SYNOPSIS Provisions UEFI boot files for explicit offline Windows and system roots. #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$WindowsRoot,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$SystemRoot
    )
    $resolvedWindows = [IO.Path]::GetFullPath($WindowsRoot)
    $resolvedSystem = [IO.Path]::GetFullPath($SystemRoot)
    $offlineWindows = Join-Path $resolvedWindows 'Windows'
    if (-not (Test-Path -LiteralPath $offlineWindows -PathType Container)) {
        throw 'The applied offline Windows directory was not found.'
    }
    if (-not (Test-Path -LiteralPath $resolvedSystem -PathType Container)) {
        throw 'The explicit EFI system root was not found.'
    }
    $command = Get-Command -Name 'bcdboot.exe' -ErrorAction SilentlyContinue
    if ($null -eq $command) {
        throw 'BCDBoot is unavailable.'
    }
    & $command $offlineWindows /s $resolvedSystem /f UEFI
    if ($LASTEXITCODE -ne 0) {
        throw "BCDBoot failed with exit code $LASTEXITCODE."
    }
    return [pscustomobject][ordered]@{
        WindowsPath = $offlineWindows
        SystemRoot = $resolvedSystem
        Firmware = 'UEFI'
    }
}

function Move-RecoveryInheritedEvidenceMarker {
    <#
    .SYNOPSIS
    Preserves evidence written by an earlier operation that arrived inside the
    applied image, so the new operation can write its own marker.

    .DESCRIPTION
    The target was verified empty before the image was applied, so a marker
    found at this point can only have come from the image (for example a volume
    that was itself restored by this platform before it was captured). Only a
    regular, bounded file that parses as this platform's evidence for a
    different operation is moved aside; the file is renamed, never deleted.
    Anything else is refused.
    #>
    param (
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][object]$Plan
    )
    $item = Get-Item -LiteralPath $Path -Force
    if ($item.PSIsContainer -or
            ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or
            $item.Length -gt 1MB) {
        throw 'The planned evidence marker already exists and is not a regular evidence file.'
    }
    $existing = $null
    try { $existing = [IO.File]::ReadAllText($Path) | ConvertFrom-Json } catch { $existing = $null }
    $schemaProperty = if ($null -eq $existing) { $null } else { $existing.PSObject.Properties['SchemaId'] }
    if ($null -eq $schemaProperty -or [string]$schemaProperty.Value -notin @(
            'winpe-recovery.restore-evidence', 'winpe-recovery.deployment-evidence')) {
        throw 'The planned evidence marker already exists and was not written by this platform.'
    }
    $idProperty = $existing.PSObject.Properties['DeploymentOperationId']
    $previousId = if ($null -eq $idProperty) { '' } else { [string]$idProperty.Value }
    if ($previousId -ieq [string]$Plan.OperationId) {
        throw 'The planned evidence marker was already written by this operation.'
    }
    $parsed = [Guid]::Empty
    $suffix = if ([Guid]::TryParse($previousId, [ref]$parsed)) { $parsed.ToString() } else {
        (Get-RecoveryUtcNow).ToString('yyyyMMddTHHmmssZ')
    }
    $archive = Join-Path (Split-Path -Parent $Path) (
        [IO.Path]::GetFileNameWithoutExtension($Path) + '.previous-' + $suffix +
        [IO.Path]::GetExtension($Path))
    if (Test-Path -LiteralPath $archive) {
        throw 'The archive for the previous evidence marker already exists.'
    }
    [IO.File]::Move($Path, $archive)
    return $archive
}

function Write-RecoveryDeploymentEvidenceMarker {
    param (
        [Parameter(Mandatory)][object]$Plan,
        [AllowNull()][System.Collections.Generic.List[string]]$Notes
    )
    $path = [string]$Plan.PlannedMutations[2].Target
    if (Test-Path -LiteralPath $path) {
        $archive = Move-RecoveryInheritedEvidenceMarker -Path $path -Plan $Plan
        if ($null -ne $Notes) {
            $Notes.Add(('The image already contained evidence from an earlier operation; it was kept as {0}.' -f
                    (Split-Path -Leaf $archive)))
        }
    }
    $parent = Split-Path -Parent $path
    [void][IO.Directory]::CreateDirectory($parent)
    $evidence = [pscustomobject][ordered]@{
        SchemaId = if ($Plan.OperationType -eq 'RestoreOfflineWindows') { 'winpe-recovery.restore-evidence' } else { 'winpe-recovery.deployment-evidence' }
        SchemaVersion = '1.0'
        DeploymentOperationId = [string]$Plan.OperationId
        DeploymentPlanFingerprint = Get-RecoveryOperationPlanFingerprint $Plan
        ImageSetId = [string]$Plan.Parameters.Source.ImageSetId
        ImagePath = [string]$Plan.Parameters.Source.ImagePath
        ImageIndex = [int]$Plan.Parameters.Source.ImageIndex
        ImageSha256 = [string]$Plan.Parameters.Source.Sha256
        ManifestSha256 = [string]$Plan.Parameters.Source.ManifestSha256
        TargetDiskStableId = [string]$Plan.Parameters.Target.DiskStableId
        TargetWindowsPartitionStableId = [string]$Plan.Parameters.Target.WindowsPartitionStableId
        TargetSystemPartitionStableId = [string]$Plan.Parameters.Target.SystemPartitionStableId
        CompletedAtUtc = (Get-RecoveryUtcNow).ToString('o')
    }
    if ($Plan.OperationType -eq 'RestoreOfflineWindows') {
        $evidence | Add-Member -NotePropertyName OperationType -NotePropertyValue 'RestoreOfflineWindows'
    }
    $temporary = $path + '.pending-' + [Guid]::NewGuid().ToString()
    [IO.File]::WriteAllText(
        $temporary,
        ($evidence | ConvertTo-Json -Depth 8) + [Environment]::NewLine,
        [Text.Encoding]::UTF8)
    [IO.File]::Move($temporary, $path)
    return $path
}

function Add-RecoveryApplicationCheckpoint {
    param([object]$Plan,[object]$Journal,[string]$EventType,[Nullable[int]]$MutationSequence,[string]$ErrorCode)
    $arguments=@{Journal=$Journal;EventType=$EventType}
    if ($null -ne $MutationSequence) { $arguments.MutationSequence=$MutationSequence }
    if (-not [string]::IsNullOrWhiteSpace($ErrorCode)) { $arguments.ErrorCode=$ErrorCode }
    $next=Add-RecoveryOperationCheckpoint @arguments
    if ($Plan.OperationType -eq 'RestoreOfflineWindows' -and (Test-Path -LiteralPath $Plan.Parameters.Restore.WorkRoot)) {
        $null=Save-RecoveryOperationJournalSnapshot -Journal $next -JournalRoot (Join-Path $Plan.Parameters.Restore.WorkRoot '.journal')
    }
    return $next
}

function New-RecoveryDeploymentCancellationResult {
    param ([object]$Plan, [object]$Journal)
    $journal = Add-RecoveryApplicationCheckpoint -Plan $Plan -Journal $Journal -EventType CancellationRequested
    $journal = Add-RecoveryApplicationCheckpoint -Plan $Plan -Journal $journal -EventType OperationCancelled
    return New-RecoveryOperationResult `
        -OperationId $Plan.OperationId `
        -OperationType $Plan.OperationType `
        -Status Cancelled `
        -ProviderId $Plan.ProviderId `
        -Data ([pscustomobject]@{ Journal = $journal }) `
        -Warnings @(
            'Cancellation was honored only at a bounded stage boundary.'
            'The target may be partially deployed and must be reinspected.'
        )
}

function Invoke-RecoveryOfflineImageApplication {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param (
        [ValidateSet('Deployment','Restore')][string]$Workflow = 'Deployment',
        [Parameter(Mandatory)][object]$Plan,
        [Parameter(Mandatory)][object]$Challenge,
        [Parameter(Mandatory)][Guid]$ConfirmedPlanId,
        [Parameter(Mandatory)][AllowEmptyString()][string]$ConfirmationText,
        [object[]]$Providers = @(Get-RecoveryImagingProviders),
        [System.Threading.CancellationToken]$CancellationToken =
            [System.Threading.CancellationToken]::None
    )

    Assert-RecoveryDeploymentExecutionPlan $Plan -Workflow $Workflow
    [void](Test-RecoveryOperationConfirmation `
        -OperationPlan $Plan `
        -Challenge $Challenge `
        -ConfirmedPlanId $ConfirmedPlanId `
        -ConfirmationText $ConfirmationText)
    Assert-RecoveryDeploymentExecutionState $Plan
    [void](Select-RecoveryImagingProvider `
        -Capability ApplyOfflineWindows `
        -Providers $Providers `
        -PreferredProviderId $Plan.ProviderId `
        -IsMutating $true)
    if (-not $PSCmdlet.ShouldProcess(
            $Plan.Parameters.Target.DiskStableId,
            'Execute confirmed existing-layout offline Windows deployment')) {
        return [pscustomobject]@{ OperationId = $Plan.OperationId; Status = 'WhatIf' }
    }

    $operationType = if ($Workflow -eq 'Restore') { 'RestoreOfflineWindows' } else { 'DeployOfflineWindows' }
    if ($Workflow -eq 'Restore') { Assert-RecoveryVolumeRestoreExecutionSource -Plan $Plan }
    $journal = New-RecoveryOperationJournal `
        -OperationPlan $Plan `
        -ResumePolicy ReinspectRequired
    if ($Workflow -eq 'Restore' -and -not $CancellationToken.IsCancellationRequested) {
        $scratch=Join-Path $Plan.Parameters.Restore.WorkRoot 'scratch'
        [void][IO.Directory]::CreateDirectory($scratch)
        [void][IO.Directory]::CreateDirectory((Join-Path $Plan.Parameters.Restore.WorkRoot '.journal'))
        $null=Save-RecoveryOperationJournalSnapshot -Journal $journal -JournalRoot (Join-Path $Plan.Parameters.Restore.WorkRoot '.journal')
    }
    $journal = Add-RecoveryApplicationCheckpoint -Plan $Plan -Journal $journal -EventType OperationStarted
    if ($CancellationToken.IsCancellationRequested) {
        return New-RecoveryDeploymentCancellationResult $Plan $journal
    }
    try {
        $journal = Add-RecoveryApplicationCheckpoint -Plan $Plan -Journal $journal -EventType MutationStarted -MutationSequence 1
        $applyParameters=@{
            ImagePath=[string]$Plan.Parameters.Source.ImagePath
            ImageIndex=[int]$Plan.Parameters.Source.ImageIndex
            ApplyPath=[string]$Plan.Parameters.Target.WindowsRoot
        }
        if ($Workflow -eq 'Restore') {
            $applyParameters.ScratchDirectory=Join-Path $Plan.Parameters.Restore.WorkRoot 'scratch'
            $applyParameters.LogPath=Join-Path $Plan.Parameters.Restore.WorkRoot 'restore-dism.log'
        }
        $apply = Invoke-RecoveryImagingOperation `
            -OperationId $Plan.OperationId `
            -OperationType ApplyOfflineWindows `
            -ProviderId $Plan.ProviderId `
            -IsMutating $true `
            -Providers $Providers `
            -Parameters $applyParameters
        if ($apply.Status -ne 'Succeeded') { throw $apply.Errors[0].TechnicalDetails }
        $journal = Add-RecoveryApplicationCheckpoint -Plan $Plan -Journal $journal -EventType MutationCompleted -MutationSequence 1
        if ($CancellationToken.IsCancellationRequested) {
            return New-RecoveryDeploymentCancellationResult $Plan $journal
        }

        $journal = Add-RecoveryApplicationCheckpoint -Plan $Plan -Journal $journal -EventType MutationStarted -MutationSequence 2
        if ($Workflow -eq 'Restore') {
            Assert-RecoveryVolumeRestoreTarget -Target $Plan.Parameters.Target -Source $Plan.Parameters.Source -RequiredFreeBytes 256MB -AllowAppliedTarget
        }
        $boot = Invoke-RecoveryUefiBootFileProvision `
            -WindowsRoot $Plan.Parameters.Target.WindowsRoot `
            -SystemRoot $Plan.Parameters.Target.SystemRoot
        $journal = Add-RecoveryApplicationCheckpoint -Plan $Plan -Journal $journal -EventType MutationCompleted -MutationSequence 2
        if ($CancellationToken.IsCancellationRequested) {
            return New-RecoveryDeploymentCancellationResult $Plan $journal
        }

        $journal = Add-RecoveryApplicationCheckpoint -Plan $Plan -Journal $journal -EventType MutationStarted -MutationSequence 3
        if ($Workflow -eq 'Restore') {
            Assert-RecoveryVolumeRestoreTarget -Target $Plan.Parameters.Target -Source $Plan.Parameters.Source -RequiredFreeBytes 128MB -AllowAppliedTarget
        }
        $evidenceNotes = New-Object System.Collections.Generic.List[string]
        $evidencePath = Write-RecoveryDeploymentEvidenceMarker -Plan $Plan -Notes $evidenceNotes
        $journal = Add-RecoveryApplicationCheckpoint -Plan $Plan -Journal $journal -EventType MutationCompleted -MutationSequence 3
        $journal = Add-RecoveryApplicationCheckpoint -Plan $Plan -Journal $journal -EventType OperationCompleted
        $verificationPlan = if ($Workflow -eq 'Restore') {
            New-RecoveryOfflineVolumeRestoreVerificationPlan -DeploymentPlan $Plan
        } else { New-RecoveryOfflineDeploymentVerificationPlan -DeploymentPlan $Plan }
        return New-RecoveryOperationResult `
            -OperationId $Plan.OperationId `
            -OperationType $Plan.OperationType `
            -Status SucceededWithWarnings `
            -ProviderId $Plan.ProviderId `
            -Data ([pscustomobject][ordered]@{
                Apply = $apply.Data
                Boot = $boot
                EvidencePath = $evidencePath
                VerificationPlan = $verificationPlan
                Journal = $journal
            }) `
            -Warnings (@('Offline image application completed but has not booted; run separate verification.') +
                $evidenceNotes.ToArray())
    }
    catch {
        if ($journal.State -eq 'Running') {
            $journal = Add-RecoveryApplicationCheckpoint `
                -Plan $Plan -Journal $journal -EventType OperationFailed -ErrorCode 'Deployment.ExecutionFailed'
        }
        return New-RecoveryOperationResult `
            -OperationId $Plan.OperationId `
            -OperationType $Plan.OperationType `
            -Status Failed `
            -ProviderId $Plan.ProviderId `
            -Data ([pscustomobject]@{ Journal = $journal; ReinspectionRequired = $true }) `
            -Errors @((New-RecoveryOperationError `
                -Code 'Deployment.ExecutionFailed' `
                -Category Imaging `
                -Stage $Plan.OperationType `
                -Message $(if ($Workflow -eq 'Restore') { 'Offline restore failed; inspect the target and retained diagnostics before retrying.' } else { 'Offline deployment failed; the target must be reinspected.' }) `
                -TechnicalDetails $_.Exception.Message `
                -ProviderId $Plan.ProviderId))
    }
}


function Invoke-RecoveryOfflineDeployment {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param (
        [Parameter(Mandatory)][object]$Plan,
        [Parameter(Mandatory)][object]$Challenge,
        [Parameter(Mandatory)][Guid]$ConfirmedPlanId,
        [Parameter(Mandatory)][AllowEmptyString()][string]$ConfirmationText,
        [object[]]$Providers = @(Get-RecoveryImagingProviders),
        [System.Threading.CancellationToken]$CancellationToken =
            [System.Threading.CancellationToken]::None
    )

    Invoke-RecoveryOfflineImageApplication @PSBoundParameters -Workflow Deployment
}

function Invoke-RecoveryOfflineVolumeRestore {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param (
        [Parameter(Mandatory)][object]$Plan,
        [Parameter(Mandatory)][object]$Challenge,
        [Parameter(Mandatory)][Guid]$ConfirmedPlanId,
        [Parameter(Mandatory)][AllowEmptyString()][string]$ConfirmationText,
        [object[]]$Providers = @(Get-RecoveryImagingProviders),
        [System.Threading.CancellationToken]$CancellationToken =
            [System.Threading.CancellationToken]::None
    )

    Invoke-RecoveryOfflineImageApplication @PSBoundParameters -Workflow Restore
}
Export-ModuleMember -Function @(
    'Invoke-RecoveryOfflineDeployment'
    'Invoke-RecoveryOfflineVolumeRestore'
    'Invoke-RecoveryUefiBootFileProvision'
)
