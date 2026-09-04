#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$srcRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $srcRoot 'Core/Operations/Recovery.Core.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Core/Confirmation/Recovery.Confirmation.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Core/Journaling/Recovery.Journaling.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Storage/Recovery.Storage.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Layout/Recovery.LayoutPlanning.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Layout/Providers/MicrosoftStorage/Recovery.Layout.MicrosoftStorage.psd1') -ErrorAction Stop

function Assert-RecoveryLayoutExecutionPlan {
    param ([Parameter(Mandatory)][object]$Plan)
    if ($Plan.SchemaId -ne 'winpe-recovery.operation-plan' -or
            $Plan.SchemaVersion -ne '1.0' -or
            $Plan.OperationType -ne 'ReconstructGptDiskLayout' -or
            -not $Plan.IsMutating -or $Plan.ProviderId -ne 'microsoft.storage' -or
            -not $Plan.Parameters.DestroysAllExistingData) {
        throw 'Layout execution requires a supported destructive Microsoft Storage plan.'
    }
    $targetStableId = [string]$Plan.Parameters.Target.DiskStableId
    if ([string]::IsNullOrWhiteSpace($targetStableId) -or
            $targetStableId -match '^\d+$' -or
            $targetStableId -match '^[A-Za-z]:?[\\/]?$') {
        throw 'Layout execution requires a stable target identity.'
    }
    if (-not ([string]$Plan.Parameters.RequiredConfirmation).Equals(
            "ERASE $targetStableId",
            [StringComparison]::Ordinal)) {
        throw 'Layout execution requires the exact target-bound ERASE phrase.'
    }
    if ($Plan.Parameters.PartitionStyle -ne 'GPT' -or
            $Plan.Parameters.BootMode -ne 'UEFI' -or
            [string]$Plan.Parameters.Target.SnapshotFingerprint -notmatch
                '^[a-f0-9]{64}$' -or
            [string]$Plan.Parameters.DesiredLayoutFingerprint -notmatch
                '^[a-f0-9]{64}$') {
        throw 'Layout execution requires complete GPT/UEFI plan fingerprints.'
    }
    if ([string]$Plan.Parameters.Target.Snapshot.StableId -ne $targetStableId -or
            [UInt64]$Plan.Parameters.Target.Snapshot.SizeBytes -ne
                [UInt64]$Plan.Parameters.Target.SizeBytes -or
            (Get-RecoveryDiskSnapshotFingerprint `
                -DiskSnapshot $Plan.Parameters.Target.Snapshot) -ne
                [string]$Plan.Parameters.Target.SnapshotFingerprint) {
        throw 'The embedded target snapshot does not match the layout plan.'
    }

    $plannedPartitions = @($Plan.Parameters.PlannedPartitions)
    if (@($plannedPartitions | Where-Object Role -eq 'WinRE').Count) {
        throw 'Initial layout execution does not support WinRE GPT attributes.'
    }
    $contracts = @(
        [pscustomobject]@{ Role = 'EFI'; GptType = '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'; Filesystem = 'FAT32' }
        [pscustomobject]@{ Role = 'MSR'; GptType = '{e3c9e316-0b5c-4db8-817d-f92df00215ae}'; Filesystem = '' }
        [pscustomobject]@{ Role = 'Windows'; GptType = '{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}'; Filesystem = 'NTFS' }
    )
    if ($plannedPartitions.Count -ne $contracts.Count) {
        throw 'Initial layout execution requires exactly EFI, MSR, and Windows partitions.'
    }
    $allocatedBytes = [UInt64]0
    for ($index = 0; $index -lt $contracts.Count; $index++) {
        $partition = $plannedPartitions[$index]
        $contract = $contracts[$index]
        if ([int]$partition.Order -ne ($index + 1) -or
                $partition.Role -ne $contract.Role -or
                [string]::IsNullOrWhiteSpace([string]$partition.Reference) -or
                [UInt64]$partition.SizeBytes -eq 0 -or
                -not ([string]$partition.GptType).Equals(
                    $contract.GptType,
                    [StringComparison]::OrdinalIgnoreCase) -or
                -not ([string]$partition.Filesystem).Equals(
                    $contract.Filesystem,
                    [StringComparison]::OrdinalIgnoreCase)) {
            throw 'Planned partitions do not match the supported EFI/MSR/Windows contract.'
        }
        $allocatedBytes += [UInt64]$partition.SizeBytes
    }
    if (@($plannedPartitions.Reference | Select-Object -Unique).Count -ne
            $plannedPartitions.Count -or
            $allocatedBytes -ne [UInt64]$Plan.Parameters.AllocatedBytes -or
            $allocatedBytes -gt [UInt64]$Plan.Parameters.Target.SizeBytes -or
            ([UInt64]$Plan.Parameters.Target.SizeBytes - $allocatedBytes) -ne
                [UInt64]$Plan.Parameters.UnallocatedBytes) {
        throw 'Planned partition references or size accounting are inconsistent.'
    }
    $expected = New-Object System.Collections.Generic.List[object]
    $expected.Add([pscustomobject]@{
            Action = 'ClearSelectedDisk'
            Source = [string]$Plan.Parameters.Target.SnapshotFingerprint
            Target = [string]$Plan.Parameters.Target.DiskStableId
            Effect = 'Remove all existing partitions and data.'
        })
    $expected.Add([pscustomobject]@{
            Action = 'InitializeSelectedDiskGpt'
            Source = $null
            Target = [string]$Plan.Parameters.Target.DiskStableId
            Effect = 'Create a new GPT partition table; Windows may add an automatic MSR partition.'
        })
    $expected.Add([pscustomobject]@{
            Action = 'NormalizeInitializedDisk'
            Source = $null
            Target = [string]$Plan.Parameters.Target.DiskStableId
            Effect = 'Remove only the automatic MSR partition, when present, before creating the exact displayed layout.'
        })
    foreach ($partition in $plannedPartitions) {
        $expected.Add([pscustomobject]@{
                Action = 'CreateGptPartition'; Source = $null
                Target = [string]$Plan.Parameters.Target.DiskStableId
                Reference = [string]$partition.Reference; Role = [string]$partition.Role
                SizeBytes = [UInt64]$partition.SizeBytes; GptType = [string]$partition.GptType
                Effect = $null
            })
        if (-not [string]::IsNullOrWhiteSpace([string]$partition.Filesystem)) {
            $expected.Add([pscustomobject]@{
                    Action = 'FormatPlannedPartition'; Source = $null
                    Target = [string]$partition.Reference
                    Reference = $null; Role = [string]$partition.Role
                    SizeBytes = $null; GptType = $null
                    Filesystem = [string]$partition.Filesystem
                    Effect = $null
                })
        }
    }
    $actual = @($Plan.PlannedMutations)
    if ($actual.Count -ne $expected.Count) {
        throw 'Displayed layout mutation count does not match the bound partition plan.'
    }
    for ($index = 0; $index -lt $expected.Count; $index++) {
        $wanted = $expected[$index]
        $found = $actual[$index]
        if ([int]$found.Sequence -ne ($index + 1) -or
                $found.Action -ne $wanted.Action -or
                [string]$found.Source -ne [string]$wanted.Source -or
                -not ([string]$found.Target).Equals($wanted.Target, [StringComparison]::OrdinalIgnoreCase)) {
            throw 'Displayed layout mutations do not match the bound partition plan.'
        }
        if ($wanted.Action -in @(
                'ClearSelectedDisk'
                'InitializeSelectedDiskGpt'
                'NormalizeInitializedDisk'
            ) -and
                [string]$found.Effect -ne [string]$wanted.Effect) {
            throw 'Displayed disk mutation effects do not match the bound partition plan.'
        }
        if ($wanted.Action -eq 'CreateGptPartition' -and
                ($found.PartitionReference -ne $wanted.Reference -or
                    $found.Role -ne $wanted.Role -or
                    [UInt64]$found.SizeBytes -ne $wanted.SizeBytes -or
                    -not ([string]$found.GptType).Equals($wanted.GptType, [StringComparison]::OrdinalIgnoreCase))) {
            throw 'Displayed partition-creation mutation differs from the bound partition plan.'
        }
        if ($wanted.Action -eq 'FormatPlannedPartition' -and
                ($found.Role -ne $wanted.Role -or $found.Filesystem -ne $wanted.Filesystem)) {
            throw 'Displayed partition-format mutation differs from the bound partition plan.'
        }
    }
}

function Get-RecoveryLayoutExecutionTarget {
    param ([Parameter(Mandatory)][object]$Plan)
    $inventory = Get-RecoveryStorageInventory
    $disks = @($inventory.Disks | Where-Object {
            -not [string]::IsNullOrWhiteSpace([string]$_.StableId) -and
            ([string]$_.StableId).Equals(
                [string]$Plan.Parameters.Target.DiskStableId,
                [StringComparison]::OrdinalIgnoreCase)
        })
    if ($disks.Count -ne 1) { throw 'The selected stable disk identity is absent or ambiguous.' }
    $disk = $disks[0]
    foreach ($property in @('IsBoot','IsSystem','IsReadOnly','IsOffline')) {
        if ($null -eq $disk.$property -or [bool]$disk.$property) {
            throw "The selected disk is unsafe at execution: $property."
        }
    }
    if ([UInt64]$disk.SizeBytes -ne [UInt64]$Plan.Parameters.Target.SizeBytes) {
        throw 'The selected disk size changed after simulation.'
    }
    $snapshot = [pscustomobject]@{
        StableId = [string]$disk.StableId
        SizeBytes = [UInt64]$disk.SizeBytes
        PartitionStyle = [string]$disk.PartitionStyle
        IsBoot = [bool]$disk.IsBoot
        IsSystem = [bool]$disk.IsSystem
        IsReadOnly = [bool]$disk.IsReadOnly
        IsOffline = [bool]$disk.IsOffline
        Partitions = @($inventory.Partitions | Where-Object {
                $_.DiskNumber -eq $disk.DiskNumber
            } | ForEach-Object {
                [pscustomobject]@{
                    StableId = [string]$_.StableId
                    OffsetBytes = [UInt64]$_.OffsetBytes
                    SizeBytes = [UInt64]$_.SizeBytes
                    Type = [string]$_.Type
                }
            })
    }
    if ((Get-RecoveryDiskSnapshotFingerprint $snapshot) -ne
            [string]$Plan.Parameters.Target.SnapshotFingerprint) {
        throw 'The complete selected disk snapshot changed after simulation.'
    }
    return $disk
}

function Select-RecoveryLayoutExecutionProvider {
    param ([object]$Plan, [object[]]$Providers)
    $matching = @($Providers | Where-Object { $_.ProviderId -eq $Plan.ProviderId })
    if ($matching.Count -ne 1) { throw 'The planned layout provider is absent or ambiguous.' }
    $provider = $matching[0]
    $available = $provider.Constraints.PSObject.Properties['Available']
    if ($null -ne $available -and -not [bool]$available.Value) {
        throw 'The planned layout provider is unavailable.'
    }
    foreach ($action in @($Plan.PlannedMutations.Action | Select-Object -Unique)) {
        $capability = @($provider.Capabilities | Where-Object {
                $_.Name -eq $action -and $_.IsMutating
            })
        if ($capability.Count -ne 1 -or -not $provider.Handlers.ContainsKey($action)) {
            throw "The planned layout provider cannot perform '$action'."
        }
    }
    return $provider
}

function Invoke-RecoveryGptLayoutReconstruction {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param (
        [Parameter(Mandatory)][object]$Plan,
        [Parameter(Mandatory)][object]$Challenge,
        [Parameter(Mandatory)][Guid]$ConfirmedPlanId,
        [Parameter(Mandatory)][AllowEmptyString()][string]$ConfirmationText,
        [object[]]$Providers = @((New-RecoveryMicrosoftStorageLayoutProvider)),
        [System.Threading.CancellationToken]$CancellationToken = [System.Threading.CancellationToken]::None
    )
    Assert-RecoveryLayoutExecutionPlan -Plan $Plan
    [void](Test-RecoveryOperationConfirmation `
        -OperationPlan $Plan `
        -Challenge $Challenge `
        -ConfirmedPlanId $ConfirmedPlanId `
        -ConfirmationText $ConfirmationText)
    $disk = Get-RecoveryLayoutExecutionTarget -Plan $Plan
    $provider = Select-RecoveryLayoutExecutionProvider `
        -Plan $Plan `
        -Providers $Providers
    if (-not $PSCmdlet.ShouldProcess(
            $Plan.Parameters.Target.DiskStableId,
            'Erase the selected disk and reconstruct its exact GPT layout')) {
        return [pscustomobject]@{ OperationId = $Plan.OperationId; Status = 'WhatIf' }
    }
    $journal = New-RecoveryOperationJournal `
        -OperationPlan $Plan `
        -ResumePolicy ReinspectRequired
    $journal = Add-RecoveryOperationCheckpoint `
        -Journal $journal `
        -Event OperationStarted
    $partitions = @{}
    try {
        foreach ($mutation in @($Plan.PlannedMutations)) {
            if ($CancellationToken.IsCancellationRequested) {
                $journal = Add-RecoveryOperationCheckpoint `
                    -Journal $journal `
                    -Event CancellationRequested
                $journal = Add-RecoveryOperationCheckpoint `
                    -Journal $journal `
                    -Event OperationCancelled
                return New-RecoveryOperationResult `
                    -OperationId $Plan.OperationId `
                    -OperationType ReconstructGptDiskLayout `
                    -Status Cancelled `
                    -ProviderId $Plan.ProviderId `
                    -Data ([pscustomobject]@{ Journal = $journal; ReinspectionRequired = $true }) `
                    -Warnings @('The disk may have a partial layout and must be reinspected.')
            }
            $journal = Add-RecoveryOperationCheckpoint `
                -Journal $journal `
                -Event MutationStarted `
                -MutationSequence $mutation.Sequence
            switch ($mutation.Action) {
                'ClearSelectedDisk' {
                    [void](& $provider.Handlers[$mutation.Action] -DiskNumber $disk.DiskNumber)
                }
                'InitializeSelectedDiskGpt' {
                    [void](& $provider.Handlers[$mutation.Action] -DiskNumber $disk.DiskNumber)
                }
                'NormalizeInitializedDisk' {
                    [void](& $provider.Handlers[$mutation.Action] -DiskNumber $disk.DiskNumber)
                }
                'CreateGptPartition' {
                    $created = & $provider.Handlers[$mutation.Action] `
                        -DiskNumber $disk.DiskNumber `
                        -SizeBytes ([UInt64]$mutation.SizeBytes) `
                        -GptType ([string]$mutation.GptType)
                    $partitions[[string]$mutation.PartitionReference] = $created
                }
                'FormatPlannedPartition' {
                    if (-not $partitions.ContainsKey([string]$mutation.Target)) {
                        throw 'A format mutation references no partition created by this operation.'
                    }
                    [void](& $provider.Handlers[$mutation.Action] `
                        -Partition $partitions[[string]$mutation.Target] `
                        -FileSystem ([string]$mutation.Filesystem))
                }
            }
            $journal = Add-RecoveryOperationCheckpoint `
                -Journal $journal `
                -Event MutationCompleted `
                -MutationSequence $mutation.Sequence
        }
        $journal = Add-RecoveryOperationCheckpoint `
            -Journal $journal `
            -Event OperationCompleted
        return New-RecoveryOperationResult `
            -OperationId $Plan.OperationId `
            -OperationType ReconstructGptDiskLayout `
            -Status SucceededWithWarnings `
            -ProviderId $Plan.ProviderId `
            -Data ([pscustomobject]@{
                Journal = $journal
                VerificationPlan = New-RecoveryLayoutVerificationPlan `
                    -LayoutPlan $Plan
                CreatedPartitionReferences = @($partitions.Keys | Sort-Object)
            }) `
            -Warnings @('The disk layout was created but no image was deployed or boot-tested.')
    }
    catch {
        if ($journal.State -eq 'Running') {
            $journal = Add-RecoveryOperationCheckpoint `
                -Journal $journal `
                -Event OperationFailed `
                -ErrorCode 'Layout.ExecutionFailed'
        }
        return New-RecoveryOperationResult `
            -OperationId $Plan.OperationId `
            -OperationType ReconstructGptDiskLayout `
            -Status Failed `
            -ProviderId $Plan.ProviderId `
            -Data ([pscustomobject]@{ Journal = $journal; ReinspectionRequired = $true }) `
            -Errors @((New-RecoveryOperationError `
                -Code 'Layout.ExecutionFailed' `
                -Category Storage `
                -Stage ReconstructGptDiskLayout `
                -Message 'GPT layout reconstruction failed; the disk must be reinspected.' `
                -TechnicalDetails $_.Exception.Message `
                -ProviderId $Plan.ProviderId))
    }
}

Export-ModuleMember -Function 'Invoke-RecoveryGptLayoutReconstruction'
