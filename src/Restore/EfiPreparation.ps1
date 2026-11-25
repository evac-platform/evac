# EFI creation is bound to a selected GPT disk and Windows partition. No disk
# clear is used; only an explicitly reviewed empty Windows target may shrink.
function Get-RecoveryRestoreEfiState {
    param([string]$DiskStableId,[string]$WindowsStableId,[string]$RepositoryDiskStableId,[string]$RepositoryPartitionStableId,[string]$WindowsRoot,[switch]$AllowNonEmpty)
    $inventory=Get-RecoveryStorageInventory
    $disk=@($inventory.Disks | Where-Object { [string]$_.StableId -ieq $DiskStableId })
    $windows=@($inventory.Partitions | Where-Object { [string]$_.StableId -ieq $WindowsStableId })
    $repo=@($inventory.Partitions | Where-Object { [string]$_.StableId -ieq $RepositoryPartitionStableId })
    $repoDisk=@($inventory.Disks | Where-Object { [string]$_.StableId -ieq $RepositoryDiskStableId })
    if ($disk.Count -ne 1 -or $windows.Count -ne 1 -or $repo.Count -ne 1 -or $repoDisk.Count -ne 1) { throw 'EFI preparation requires unique fresh disk and partition identities.' }
    if ($windows[0].DiskNumber -ne $disk[0].DiskNumber -or $repo[0].DiskNumber -ne $repoDisk[0].DiskNumber -or
        $disk[0].DiskNumber -eq $repo[0].DiskNumber) { throw 'EFI preparation requires a selected Windows partition and an image repository on a different disk.' }
    $unsafe=Get-RecoveryRestoreUnsafeReason @($disk[0],$windows[0])
    if ($unsafe) { throw "EFI target is unsafe: $unsafe" }
    if ($disk[0].PartitionStyle -ne 'GPT' -or $windows[0].PartitionRole -ne 'BasicData' -or $windows[0].FileSystem -ne 'NTFS') { throw 'EFI preparation requires a basic NTFS Windows partition on GPT.' }
    $own=@($inventory.Partitions | Where-Object DiskNumber -eq $disk[0].DiskNumber | Sort-Object OffsetBytes)
    if (@($own | Where-Object PartitionRole -eq 'EfiSystem').Count -ne 0) { throw 'An EFI partition already exists. Select a usable FAT32 EFI partition; an existing EFI partition will not be reformatted.' }
    if (@($windows[0].AccessPaths | Where-Object { [string]$_ -ieq $WindowsRoot }).Count -ne 1 -or -not (Test-Path -LiteralPath $WindowsRoot -PathType Container)) { throw 'The Windows root is not bound to the selected partition.' }
    if (-not $AllowNonEmpty -and @(Get-ChildItem -LiteralPath $WindowsRoot -Force -ErrorAction Stop).Count -ne 0) { throw 'EFI creation requires the selected Windows target to be empty first.' }
    $snapshot=@($own | ForEach-Object {
        if ($null -eq $_.OffsetBytes -or $null -eq $_.SizeBytes -or [UInt64]$_.SizeBytes -eq 0 -or [string]::IsNullOrWhiteSpace([string]$_.StableId)) { throw 'Partition geometry or stable identity is unavailable.' }
        [pscustomobject]@{StableId=[string]$_.StableId;OffsetBytes=[UInt64]$_.OffsetBytes;SizeBytes=[UInt64]$_.SizeBytes;Role=[string]$_.PartitionRole}
    })
    [UInt64]$end=1MB
    foreach ($p in $snapshot) {
        if ($p.OffsetBytes -lt $end -or [decimal]$p.OffsetBytes+$p.SizeBytes -gt [decimal]$disk[0].SizeBytes-1MB) { throw 'The selected disk has overlapping or unsupported partition geometry.' }
        $end=$p.OffsetBytes+$p.SizeBytes
    }
    return [pscustomobject]@{Disk=$disk[0];Windows=$windows[0];Partitions=$snapshot}
}

function Get-RecoveryRestoreShrinkMinimumNative {
    param([int]$DiskNumber,[int]$PartitionNumber)
    return [UInt64](Get-PartitionSupportedSize -DiskNumber $DiskNumber -PartitionNumber $PartitionNumber -ErrorAction Stop).SizeMin
}

function New-RecoveryRestoreEfiPlan {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$TargetDiskStableId,[Parameter(Mandatory)][string]$TargetWindowsPartitionStableId,
        [Parameter(Mandatory)][string]$WindowsRoot,[Parameter(Mandatory)][string]$RepositoryDiskStableId,
        [Parameter(Mandatory)][string]$RepositoryPartitionStableId,[Parameter(Mandatory)][UInt64]$RequiredWindowsBytes,
        [Parameter(Mandatory)][Guid]$ImageSetId,[switch]$WindowsWillBeFormatted,[Guid]$OperationId=[Guid]::NewGuid())
    $live=Get-RecoveryRestoreEfiState -DiskStableId $TargetDiskStableId -WindowsStableId $TargetWindowsPartitionStableId `
        -RepositoryDiskStableId $RepositoryDiskStableId -RepositoryPartitionStableId $RepositoryPartitionStableId -WindowsRoot $WindowsRoot -AllowNonEmpty:$WindowsWillBeFormatted
    [UInt64]$offset=0; [UInt64]$cursor=1MB
    foreach ($p in $live.Partitions) {
        if ([decimal]$p.OffsetBytes-$cursor -ge 260MB) { $offset=$cursor;break }
        $cursor=[UInt64]([Math]::Ceiling(([double]$p.OffsetBytes+$p.SizeBytes)/1MB))*[UInt64]1MB
    }
    if ($offset -eq 0 -and [decimal]$live.Disk.SizeBytes-1MB-$cursor -ge 260MB) { $offset=$cursor }
    [UInt64]$windowsSize=$live.Windows.SizeBytes
    if ($offset -eq 0) {
        if ($windowsSize -le 262MB) { throw 'There is no safe space to create an EFI partition.' }
        $windowsSize=[UInt64]([Math]::Floor(([double]$windowsSize-262MB)/1MB))*[UInt64]1MB
        if ([decimal]$windowsSize -lt [decimal]$RequiredWindowsBytes+64MB -or [UInt64]$live.Windows.OffsetBytes % 1MB -ne 0) { throw 'Creating EFI would leave insufficient or unsupported Windows capacity.' }
        if (-not $WindowsWillBeFormatted) {
            $minimum=Get-RecoveryRestoreShrinkMinimumNative -DiskNumber $live.Disk.DiskNumber -PartitionNumber $live.Windows.PartitionNumber
            if ($windowsSize -lt $minimum) { throw 'Windows cannot safely shrink the selected empty partition enough for EFI.' }
        }
        $offset=[UInt64]$live.Windows.OffsetBytes+$windowsSize
    }
    if ([decimal]$windowsSize -lt [decimal]$RequiredWindowsBytes+64MB) { throw 'The Windows partition is too small for the selected image.' }
    $mutations=New-Object Collections.Generic.List[object]
    if ($windowsSize -lt [UInt64]$live.Windows.SizeBytes) {
        $mutations.Add([pscustomobject]@{Sequence=1;Action='ShrinkEmptyWindowsPartition';Target=$TargetWindowsPartitionStableId;SizeBytes=$windowsSize})
    }
    $mutations.Add([pscustomobject]@{Sequence=$mutations.Count+1;Action='CreateEfiPartition';Target=$TargetDiskStableId;OffsetBytes=$offset;SizeBytes=[UInt64]260MB})
    $mutations.Add([pscustomobject]@{Sequence=$mutations.Count+1;Action='FormatNewEfiFat32';Target=$TargetDiskStableId})
    $mutations.Add([pscustomobject]@{Sequence=$mutations.Count+1;Action='AssignRestoreAccessPaths';Target=$TargetDiskStableId})
    New-RecoveryOperationPlan -OperationId $OperationId -OperationType PrepareRestoreEfi -IsMutating $true -ProviderId microsoft.storage `
        -Parameters @{RequiredConfirmation=('PREPARE EFI '+$TargetDiskStableId);ImageSetId=$ImageSetId;RepositoryDiskStableId=$RepositoryDiskStableId;RepositoryPartitionStableId=$RepositoryPartitionStableId;
            Target=[pscustomobject]@{DiskStableId=$TargetDiskStableId;DiskSizeBytes=[UInt64]$live.Disk.SizeBytes;WindowsPartitionStableId=$TargetWindowsPartitionStableId;WindowsRoot=$WindowsRoot;WindowsSizeBytes=$windowsSize;RequiredWindowsBytes=$RequiredWindowsBytes;EfiOffsetBytes=$offset;EfiSizeBytes=[UInt64]260MB;Partitions=$live.Partitions}} `
        -PlannedMutations $mutations.ToArray() -Warnings @('Only the selected empty Windows partition may shrink. Existing partitions are never formatted to create EFI. An EFI creation failure can leave the disk partly prepared; inspect it before retrying.')
}

function Assert-RecoveryRestoreEfiGeometry {
    param([object]$Plan,[object]$Live,[UInt64]$WindowsSize)
    $target=$Plan.Parameters.Target
    if ([UInt64]$Live.Disk.SizeBytes -ne [UInt64]$target.DiskSizeBytes -or $Live.Partitions.Count -ne @($target.Partitions).Count) { throw 'EFI target disk geometry changed after review.' }
    foreach ($expected in @($target.Partitions)) {
        $actual=@($Live.Partitions | Where-Object StableId -eq $expected.StableId)
        $size=if ($expected.StableId -eq $target.WindowsPartitionStableId) { $WindowsSize } else { [UInt64]$expected.SizeBytes }
        if ($actual.Count -ne 1 -or $actual[0].OffsetBytes -ne $expected.OffsetBytes -or $actual[0].SizeBytes -ne $size -or $actual[0].Role -ne $expected.Role) { throw 'EFI target partitions changed after review.' }
    }
    [UInt64]$offset=$target.EfiOffsetBytes
    if ([UInt64]$target.EfiSizeBytes -ne 260MB -or $offset -lt 1MB -or $offset % 1MB -ne 0 -or [decimal]$offset+260MB -gt [decimal]$Live.Disk.SizeBytes-1MB) { throw 'The planned EFI extent is invalid.' }
    foreach ($p in $Live.Partitions) {
        if ([decimal]$offset -lt [decimal]$p.OffsetBytes+$p.SizeBytes -and [decimal]$offset+260MB -gt $p.OffsetBytes) { throw 'The planned EFI extent overlaps an existing partition.' }
    }
}

function Invoke-RecoveryRestoreWindowsShrinkNative {
    param([int]$DiskNumber,[int]$PartitionNumber,[string]$StableId,[UInt64]$SizeBytes)
    $p=Get-Partition -DiskNumber $DiskNumber -PartitionNumber $PartitionNumber -ErrorAction Stop
    if (([string]$p.Guid).Trim('{}') -ine $StableId.Trim('{}')) { throw 'Windows partition identity changed before shrinking.' }
    [void](Resize-Partition -InputObject $p -Size $SizeBytes -Confirm:$false -ErrorAction Stop)
}
function Invoke-RecoveryRestoreEfiCreateNative {
    param([int]$DiskNumber,[UInt64]$OffsetBytes)
    return New-Partition -DiskNumber $DiskNumber -Offset $OffsetBytes -Size 260MB -GptType '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -ErrorAction Stop
}
function Invoke-RecoveryRestoreNewEfiFormatNative {
    param([object]$Partition)
    $fresh=Get-Partition -DiskNumber $Partition.DiskNumber -PartitionNumber $Partition.PartitionNumber -ErrorAction Stop
    if ([string]$fresh.Guid -ine [string]$Partition.Guid -or $fresh.Offset -ne $Partition.Offset -or $fresh.Size -ne 260MB -or
        ([string]$fresh.GptType).Trim('{}') -ine 'c12a7328-f81f-11d2-ba4b-00a0c93ec93b') { throw 'The newly created EFI partition changed before formatting.' }
    [void](Format-Volume -Partition $fresh -FileSystem FAT32 -NewFileSystemLabel System -Force -Confirm:$false -ErrorAction Stop)
}

function Invoke-RecoveryRestoreEfiPreparation {
    [CmdletBinding(SupportsShouldProcess,ConfirmImpact='High')]
    param([Parameter(Mandatory)][object]$Plan,[Parameter(Mandatory)][object]$Challenge,[Parameter(Mandatory)][Guid]$ConfirmedPlanId,[Parameter(Mandatory)][AllowEmptyString()][string]$ConfirmationText)
    if ($Plan.SchemaId -ne 'winpe-recovery.operation-plan' -or $Plan.SchemaVersion -ne '1.0' -or
        $Plan.OperationType -ne 'PrepareRestoreEfi' -or -not $Plan.IsMutating -or $Plan.ProviderId -ne 'microsoft.storage' -or
        [string]$Plan.Parameters.RequiredConfirmation -cne ('PREPARE EFI '+[string]$Plan.Parameters.Target.DiskStableId)) { throw 'An exact EFI preparation plan is required.' }
    [void](Test-RecoveryOperationConfirmation -OperationPlan $Plan -Challenge $Challenge -ConfirmedPlanId $ConfirmedPlanId -ConfirmationText $ConfirmationText)
    $t=$Plan.Parameters.Target
    $live=Get-RecoveryRestoreEfiState -DiskStableId $t.DiskStableId -WindowsStableId $t.WindowsPartitionStableId -RepositoryDiskStableId $Plan.Parameters.RepositoryDiskStableId -RepositoryPartitionStableId $Plan.Parameters.RepositoryPartitionStableId -WindowsRoot $t.WindowsRoot
    $original=@($t.Partitions | Where-Object StableId -eq $t.WindowsPartitionStableId)
    if ($original.Count -ne 1 -or [UInt64]$t.WindowsSizeBytes -gt [UInt64]$original[0].SizeBytes -or [UInt64]$t.WindowsSizeBytes -lt [UInt64]$t.RequiredWindowsBytes) { throw 'The planned Windows resize is invalid.' }
    # Validate exact mutation declarations and the extent after the proposed shrink.
    $projected=[pscustomobject]@{Disk=$live.Disk;Partitions=@($live.Partitions | ForEach-Object {
        [pscustomobject]@{StableId=$_.StableId;OffsetBytes=$_.OffsetBytes;SizeBytes=$(if ($_.StableId -eq $t.WindowsPartitionStableId) { [UInt64]$t.WindowsSizeBytes } else { $_.SizeBytes });Role=$_.Role}
    })}
    Assert-RecoveryRestoreEfiGeometry -Plan $Plan -Live $projected -WindowsSize $t.WindowsSizeBytes
    foreach ($p in $live.Partitions) {
        $expected=@($t.Partitions | Where-Object StableId -eq $p.StableId)
        if ($expected.Count -ne 1 -or $expected[0].OffsetBytes -ne $p.OffsetBytes -or $expected[0].SizeBytes -ne $p.SizeBytes) { throw 'EFI target geometry changed after review.' }
    }
    $actions=@($Plan.PlannedMutations.Action)
    $expectedActions=@($(if ($t.WindowsSizeBytes -lt $original[0].SizeBytes) { 'ShrinkEmptyWindowsPartition' });'CreateEfiPartition';'FormatNewEfiFat32';'AssignRestoreAccessPaths')
    if (($actions -join '|') -cne ($expectedActions -join '|')) { throw 'EFI mutation declarations do not match the plan.' }
    for ($i=0;$i -lt $actions.Count;$i++) {
        $m=$Plan.PlannedMutations[$i]
        $id=if ($m.Action -eq 'ShrinkEmptyWindowsPartition') { $t.WindowsPartitionStableId } else { $t.DiskStableId }
        if ($m.Sequence -ne $i+1 -or [string]$m.Target -ine [string]$id) { throw 'EFI mutation target does not match the plan.' }
        if ($m.Action -eq 'ShrinkEmptyWindowsPartition' -and $m.SizeBytes -ne $t.WindowsSizeBytes) { throw 'Displayed Windows resize differs from execution.' }
        if ($m.Action -eq 'CreateEfiPartition' -and ($m.SizeBytes -ne 260MB -or $m.OffsetBytes -ne $t.EfiOffsetBytes)) { throw 'Displayed EFI extent differs from execution.' }
    }
    if (-not $PSCmdlet.ShouldProcess($t.DiskStableId,'Prepare EFI for the selected Windows restore')) { return [pscustomobject]@{Status='WhatIf'} }
    $journal=New-RecoveryOperationJournal -OperationPlan $Plan -ResumePolicy ReinspectRequired
    $journal=Add-RecoveryOperationCheckpoint -Journal $journal -Event OperationStarted
    try {
        $step=0
        if ($t.WindowsSizeBytes -lt $original[0].SizeBytes) {
            if ([UInt64]$t.WindowsSizeBytes -lt (Get-RecoveryRestoreShrinkMinimumNative -DiskNumber $live.Disk.DiskNumber -PartitionNumber $live.Windows.PartitionNumber)) { throw 'Windows no longer supports the planned shrink.' }
            $step++;$journal=Add-RecoveryOperationCheckpoint -Journal $journal -Event MutationStarted -MutationSequence $step
            Invoke-RecoveryRestoreWindowsShrinkNative -DiskNumber $live.Disk.DiskNumber -PartitionNumber $live.Windows.PartitionNumber -StableId $t.WindowsPartitionStableId -SizeBytes $t.WindowsSizeBytes
            $journal=Add-RecoveryOperationCheckpoint -Journal $journal -Event MutationCompleted -MutationSequence $step
        }
        $live=Get-RecoveryRestoreEfiState -DiskStableId $t.DiskStableId -WindowsStableId $t.WindowsPartitionStableId -RepositoryDiskStableId $Plan.Parameters.RepositoryDiskStableId -RepositoryPartitionStableId $Plan.Parameters.RepositoryPartitionStableId -WindowsRoot $t.WindowsRoot
        Assert-RecoveryRestoreEfiGeometry -Plan $Plan -Live $live -WindowsSize $t.WindowsSizeBytes
        $step++;$journal=Add-RecoveryOperationCheckpoint -Journal $journal -Event MutationStarted -MutationSequence $step
        $efi=Invoke-RecoveryRestoreEfiCreateNative -DiskNumber $live.Disk.DiskNumber -OffsetBytes $t.EfiOffsetBytes
        if ($null -eq $efi -or $efi.DiskNumber -ne $live.Disk.DiskNumber -or $efi.Offset -ne $t.EfiOffsetBytes -or $efi.Size -ne 260MB -or [string]::IsNullOrWhiteSpace([string]$efi.Guid)) { throw 'New EFI identity or geometry is invalid.' }
        $journal=Add-RecoveryOperationCheckpoint -Journal $journal -Event MutationCompleted -MutationSequence $step
        $step++;$journal=Add-RecoveryOperationCheckpoint -Journal $journal -Event MutationStarted -MutationSequence $step
        Invoke-RecoveryRestoreNewEfiFormatNative -Partition $efi
        $journal=Add-RecoveryOperationCheckpoint -Journal $journal -Event MutationCompleted -MutationSequence $step
        $step++;$journal=Add-RecoveryOperationCheckpoint -Journal $journal -Event MutationStarted -MutationSequence $step
        $roots=Set-RecoveryRestoreTargetAccessPaths -DiskStableId $t.DiskStableId -WindowsPartitionStableId $t.WindowsPartitionStableId -SystemPartitionStableId ([string]$efi.Guid).Trim('{}')
        $journal=Add-RecoveryOperationCheckpoint -Journal $journal -Event MutationCompleted -MutationSequence $step
        $journal=Add-RecoveryOperationCheckpoint -Journal $journal -Event OperationCompleted
        return New-RecoveryOperationResult -OperationId $Plan.OperationId -OperationType PrepareRestoreEfi -Status Succeeded -ProviderId microsoft.storage -Data ([pscustomobject]@{Journal=$journal;EfiStableId=([string]$efi.Guid).Trim('{}');WindowsRoot=$roots.WindowsRoot;SystemRoot=$roots.SystemRoot})
    } catch {
        if ($journal.State -eq 'Running') { $journal=Add-RecoveryOperationCheckpoint -Journal $journal -Event OperationFailed -ErrorCode Restore.EfiPreparationFailed }
        return New-RecoveryOperationResult -OperationId $Plan.OperationId -OperationType PrepareRestoreEfi -Status Failed -ProviderId microsoft.storage -Data ([pscustomobject]@{Journal=$journal}) `
            -Errors @((New-RecoveryOperationError -Code Restore.EfiPreparationFailed -Category Storage -Stage PrepareRestoreEfi -Message 'EFI preparation failed; the disk may be partly prepared. Inspect it before retrying; do not wipe it again.' -TechnicalDetails $_.Exception.Message -ProviderId microsoft.storage))
    }
}
