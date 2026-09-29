#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$srcRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $srcRoot 'Core/Operations/Recovery.Core.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Core/Confirmation/Recovery.Confirmation.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Core/Journaling/Recovery.Journaling.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Storage/Recovery.Storage.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'BootRepair/Recovery.BootRepairPlanning.psd1') -ErrorAction Stop

function Test-RecoveryBootRepairAccessPath {
    param ([string]$Root, [object]$Partition)
    $resolvedRoot = [IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    foreach ($accessPath in @($Partition.AccessPaths)) {
        if ([string]::IsNullOrWhiteSpace([string]$accessPath)) { continue }
        try {
            if ($resolvedRoot.Equals(
                    [IO.Path]::GetFullPath([string]$accessPath).TrimEnd('\', '/'),
                    [StringComparison]::OrdinalIgnoreCase)) { return $true }
        }
        catch { continue }
    }
    return $false
}

function Assert-RecoveryBootRepairSafeTargetState {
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
            throw "The $($target.Kind) is not explicitly addressable for boot repair."
        }
        foreach ($name in @('IsBoot','IsSystem','IsReadOnly','IsOffline')) {
            $property = $target.Object.PSObject.Properties[$name]
            if ($null -eq $property -or $property.Value -isnot [bool]) {
                throw "The $($target.Kind) safety state is unknown: $name."
            }
            if ([bool]$property.Value) {
                throw "The $($target.Kind) is unsafe for boot repair: $name is true."
            }
        }
    }
    if ([string]$SystemPartition.PartitionRole -ne 'EfiSystem') {
        throw 'The selected boot-repair system partition is not an EFI system partition.'
    }
    if ([string]$WindowsPartition.PartitionRole -notin @(
            'BasicData', 'DataOrUnknown')) {
        throw 'The selected boot-repair Windows partition is not a supported data partition.'
    }
}

function Assert-RecoveryBootRepairExecutionPlan {
    param ([Parameter(Mandatory)][object]$Plan)
    if ($Plan.SchemaId -ne 'winpe-recovery.operation-plan' -or
            $Plan.SchemaVersion -ne '1.0' -or
            $Plan.OperationType -ne 'RepairUefiBootFiles' -or
            -not $Plan.IsMutating -or
            $Plan.ProviderId -ne 'microsoft.bcdboot' -or
            @($Plan.PlannedMutations).Count -ne 1 -or
            $Plan.PlannedMutations[0].Action -ne 'CreateOrReplaceUefiBootFiles') {
        throw 'Boot-repair execution requires a supported one-stage Microsoft BCDBoot plan.'
    }
    if ($Plan.Parameters.RepartitionDisk -or $Plan.Parameters.FormatPartitions) {
        throw 'Boot repair cannot repartition or format storage.'
    }
    $mutation = $Plan.PlannedMutations[0]
    if (-not ([string]$mutation.Source).Equals(
            [string]$Plan.Parameters.Target.WindowsRoot,
            [StringComparison]::OrdinalIgnoreCase) -or
            -not ([string]$mutation.Target).Equals(
                [string]$Plan.Parameters.Target.SystemRoot,
                [StringComparison]::OrdinalIgnoreCase) -or
            -not ([string]$mutation.TargetDiskStableId).Equals(
                [string]$Plan.Parameters.Target.DiskStableId,
                [StringComparison]::OrdinalIgnoreCase) -or
            -not ([string]$mutation.TargetPartitionStableId).Equals(
                [string]$Plan.Parameters.Target.SystemPartitionStableId,
                [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Displayed boot-repair mutation does not exactly match the bound execution parameters.'
    }
}

function Assert-RecoveryBootRepairExecutionState {
    param ([Parameter(Mandatory)][object]$Plan)
    foreach ($root in @(
            [string]$Plan.Parameters.Target.WindowsRoot
            [string]$Plan.Parameters.Target.SystemRoot
        )) {
        if (-not (Test-Path -LiteralPath $root -PathType Container)) {
            throw "An explicitly planned boot-repair root is unavailable: $root"
        }
        $item = Get-Item -LiteralPath $root -Force -ErrorAction Stop
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'Boot-repair roots must not be reparse points.'
        }
    }

    $inventory = Get-RecoveryStorageInventory
    $disks = @($inventory.Disks | Where-Object {
            -not [string]::IsNullOrWhiteSpace([string]$_.StableId) -and
            ([string]$_.StableId).Equals(
                [string]$Plan.Parameters.Target.DiskStableId,
                [StringComparison]::OrdinalIgnoreCase)
        })
    if ($disks.Count -ne 1 -or [string]$disks[0].PartitionStyle -ne 'GPT') {
        throw 'The selected GPT disk stable identity changed after diagnosis.'
    }
    $partitions = @($inventory.Partitions | Where-Object {
            $_.DiskNumber -eq $disks[0].DiskNumber -and
            -not [string]::IsNullOrWhiteSpace([string]$_.StableId)
        })
    $windows = @($partitions | Where-Object {
            ([string]$_.StableId).Equals(
                [string]$Plan.Parameters.Target.WindowsPartitionStableId,
                [StringComparison]::OrdinalIgnoreCase)
        })
    $system = @($partitions | Where-Object {
            ([string]$_.StableId).Equals(
                [string]$Plan.Parameters.Target.SystemPartitionStableId,
                [StringComparison]::OrdinalIgnoreCase)
        })
    if ($windows.Count -ne 1 -or $system.Count -ne 1) {
        throw 'A selected boot-repair partition identity or parent disk changed after diagnosis.'
    }
    Assert-RecoveryBootRepairSafeTargetState `
        -Disk $disks[0] `
        -WindowsPartition $windows[0] `
        -SystemPartition $system[0]
    if (-not (Test-RecoveryBootRepairAccessPath `
                $Plan.Parameters.Target.WindowsRoot $windows[0]) -or
            -not (Test-RecoveryBootRepairAccessPath `
                $Plan.Parameters.Target.SystemRoot $system[0])) {
        throw 'A boot-repair root is not attached to its selected stable partition.'
    }

    $diagnosis = Get-RecoveryBootDiagnosis `
        -DiskStableId $Plan.Parameters.Target.DiskStableId `
        -WindowsPartitionStableId $Plan.Parameters.Target.WindowsPartitionStableId `
        -WindowsRoot $Plan.Parameters.Target.WindowsRoot `
        -SystemPartitionStableId $Plan.Parameters.Target.SystemPartitionStableId `
        -SystemRoot $Plan.Parameters.Target.SystemRoot `
        -LayoutSnapshot $Plan.Parameters.Target.LayoutSnapshot
    if ($diagnosis.State -ne 'Repairable' -or
            -not ([string]$diagnosis.EvidenceFingerprint).Equals(
                [string]$Plan.Parameters.DiagnosisFingerprint,
                [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Boot diagnosis evidence or repairability changed before execution.'
    }
}

function Invoke-RecoveryBcdBoot {
    <# .SYNOPSIS Runs BCDBoot for explicit offline Windows and EFI roots. #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$WindowsRoot,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$SystemRoot
    )
    $offlineWindows = Join-Path ([IO.Path]::GetFullPath($WindowsRoot)) 'Windows'
    $resolvedSystem = [IO.Path]::GetFullPath($SystemRoot)
    $command = Get-Command -Name 'bcdboot.exe' -ErrorAction SilentlyContinue
    if ($null -eq $command) { throw 'BCDBoot is unavailable.' }
    $output = @(& $command $offlineWindows /s $resolvedSystem /f UEFI 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw "BCDBoot failed with exit code $LASTEXITCODE."
    }
    return [pscustomobject][ordered]@{
        WindowsPath = $offlineWindows
        SystemRoot = $resolvedSystem
        Firmware = 'UEFI'
        ExitCode = 0
        OutputLineCount = $output.Count
    }
}

function Invoke-RecoveryUefiBootRepair {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param (
        [Parameter(Mandatory)][object]$Plan,
        [Parameter(Mandatory)][object]$Challenge,
        [Parameter(Mandatory)][Guid]$ConfirmedPlanId,
        [Parameter(Mandatory)][AllowEmptyString()][string]$ConfirmationText,
        [System.Threading.CancellationToken]$CancellationToken =
            [System.Threading.CancellationToken]::None
    )
    Assert-RecoveryBootRepairExecutionPlan $Plan
    [void](Test-RecoveryOperationConfirmation `
        -OperationPlan $Plan `
        -Challenge $Challenge `
        -ConfirmedPlanId $ConfirmedPlanId `
        -ConfirmationText $ConfirmationText)
    Assert-RecoveryBootRepairExecutionState $Plan
    if (-not $PSCmdlet.ShouldProcess(
            $Plan.Parameters.Target.DiskStableId,
            'Execute confirmed UEFI boot repair')) {
        return [pscustomobject]@{ OperationId = $Plan.OperationId; Status = 'WhatIf' }
    }
    $journal = New-RecoveryOperationJournal $Plan ReinspectRequired
    $journal = Add-RecoveryOperationCheckpoint $journal OperationStarted
    if ($CancellationToken.IsCancellationRequested) {
        $journal = Add-RecoveryOperationCheckpoint $journal CancellationRequested
        $journal = Add-RecoveryOperationCheckpoint $journal OperationCancelled
        return New-RecoveryOperationResult `
            -OperationId $Plan.OperationId `
            -OperationType RepairUefiBootFiles `
            -Status Cancelled `
            -ProviderId $Plan.ProviderId `
            -Data ([pscustomobject]@{ Journal = $journal })
    }
    try {
        $journal = Add-RecoveryOperationCheckpoint $journal MutationStarted -MutationSequence 1
        $repair = Invoke-RecoveryBcdBoot `
            -WindowsRoot $Plan.Parameters.Target.WindowsRoot `
            -SystemRoot $Plan.Parameters.Target.SystemRoot
        $journal = Add-RecoveryOperationCheckpoint $journal MutationCompleted -MutationSequence 1
        $journal = Add-RecoveryOperationCheckpoint $journal OperationCompleted
        return New-RecoveryOperationResult `
            -OperationId $Plan.OperationId `
            -OperationType RepairUefiBootFiles `
            -Status SucceededWithWarnings `
            -ProviderId $Plan.ProviderId `
            -Data ([pscustomobject][ordered]@{
                Repair = $repair
                VerificationPlan = New-RecoveryBootRepairVerificationPlan $Plan
                Journal = $journal
            }) `
            -Warnings @('Offline boot files were rebuilt but Windows has not been boot-tested.')
    }
    catch {
        if ($journal.State -eq 'Running') {
            $journal = Add-RecoveryOperationCheckpoint `
                $journal OperationFailed -ErrorCode 'BootRepair.ExecutionFailed'
        }
        return New-RecoveryOperationResult `
            -OperationId $Plan.OperationId `
            -OperationType RepairUefiBootFiles `
            -Status Failed `
            -ProviderId $Plan.ProviderId `
            -Data ([pscustomobject]@{ Journal = $journal; ReinspectionRequired = $true }) `
            -Errors @((New-RecoveryOperationError `
                -Code 'BootRepair.ExecutionFailed' `
                -Category Storage `
                -Stage RepairUefiBootFiles `
                -Message 'UEFI boot repair failed; the target must be reinspected.' `
                -TechnicalDetails $_.Exception.Message `
                -ProviderId $Plan.ProviderId))
    }
}

Export-ModuleMember -Function @(
    'Invoke-RecoveryBcdBoot'
    'Invoke-RecoveryUefiBootRepair'
)
