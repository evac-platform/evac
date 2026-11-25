#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Prepares the target of a Windows volume restore: lists safe candidates with the
# reason every other disk or partition was left out, builds the layout used to
# wipe a whole disk, formats one existing Windows partition under a confirmed
# plan, and gives the target partitions the drive letters Restore requires.
# Whole-disk wiping stays in Recovery.LayoutExecution. Missing-EFI preparation
# creates only a reviewed free extent, optionally shrinking an empty Windows
# target; it never clears a disk or formats an existing partition for EFI.
$srcRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $srcRoot 'Core/Operations/Recovery.Core.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Core/Confirmation/Recovery.Confirmation.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Core/Journaling/Recovery.Journaling.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Storage/Recovery.Storage.psd1') -ErrorAction Stop

$script:EfiPartitionBytes = [UInt64]260MB
$script:MsrPartitionBytes = [UInt64]16MB
$script:GptSlackBytes = [UInt64]2MB
$script:MinimumWindowsBytes = [UInt64]1GB
. (Join-Path $PSScriptRoot 'EfiPreparation.ps1')

function Get-RecoveryRestorePrepValue {
    param ([AllowNull()][object]$InputObject, [Parameter(Mandatory)][string]$Name, [AllowNull()][object]$Default = $null)
    if ($null -eq $InputObject) { return $Default }
    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) { return $Default }
    return $property.Value
}

function Get-RecoveryRestoreUnsafeReason {
    <#
    .SYNOPSIS
    Names why a disk or partition cannot be a Restore target, or returns ''.
    Unknown flag values count as unsafe, exactly as in Restore's own checks.
    #>
    param ([Parameter(Mandatory)][object[]]$Items)
    foreach ($item in $Items) {
        foreach ($flag in @('IsBoot', 'IsSystem', 'IsOffline', 'IsReadOnly')) {
            $value = Get-RecoveryRestorePrepValue $item $flag $null
            if ($value -isnot [bool]) { return ('{0} is unknown' -f $flag) }
            if ($value) { return ('{0} is set' -f $flag) }
        }
        if ((Get-RecoveryRestorePrepValue $item 'AddressableForMutation' $false) -ne $true) {
            return 'it cannot be addressed safely'
        }
        if (@(Get-RecoveryRestorePrepValue $item 'ProtectedReasons' @()) -contains 'TechnicianDefined') {
            return 'it is protected'
        }
    }
    return ''
}

function Get-RecoveryRestoreDriveRoot {
    param ([Parameter(Mandatory)][object]$Partition)
    $roots = @(@(Get-RecoveryRestorePrepValue $Partition 'AccessPaths' @()) |
        Where-Object { [string]$_ -match '^[A-Za-z]:\\$' } | Select-Object -Unique)
    if ($roots.Count -eq 1) { return [string]$roots[0] }
    return ''
}

function New-RecoveryRestoreWipeLayoutDocument {
    <#
    .SYNOPSIS
    Builds the EFI, MSR and Windows layout used when a whole disk is wiped for a
    Windows volume restore. Volume captures carry no disk layout of their own.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][Guid]$ImageSetId,
        [Parameter(Mandatory)][UInt64]$DiskSizeBytes
    )
    $overhead = $script:EfiPartitionBytes + $script:MsrPartitionBytes + $script:GptSlackBytes
    if ($DiskSizeBytes -lt ($overhead + $script:MinimumWindowsBytes)) {
        throw 'The disk is too small for an EFI, MSR and Windows layout.'
    }
    $windowsBytes = [UInt64]([Math]::Floor([double]($DiskSizeBytes - $overhead) / 1MB)) * [UInt64]1MB
    return [pscustomobject][ordered]@{
        SchemaId = 'winpe-recovery.image-set-layout'
        SchemaVersion = '1.0'
        ImageSetId = $ImageSetId.ToString()
        LayoutKind = 'SemanticDisk'
        PartitionStyle = 'GPT'
        BootMode = 'UEFI'
        Partitions = @(
            [pscustomobject][ordered]@{ Order = 1; Role = 'EFI'; SizeBytes = $script:EfiPartitionBytes; Filesystem = 'FAT32' }
            [pscustomobject][ordered]@{ Order = 2; Role = 'MSR'; SizeBytes = $script:MsrPartitionBytes; Filesystem = $null }
            [pscustomobject][ordered]@{ Order = 3; Role = 'Windows'; SizeBytes = $windowsBytes; Filesystem = 'NTFS' }
        )
    }
}

function New-RecoveryRestoreDiskSnapshot {
    # The same shape Recovery.LayoutExecution rebuilds immediately before it
    # clears a disk, so its fingerprint matches at execution time.
    param ([Parameter(Mandatory)][object]$Disk, [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Partitions)
    return [pscustomobject]@{
        StableId = [string]$Disk.StableId
        SizeBytes = [UInt64]$Disk.SizeBytes
        PartitionStyle = [string]$Disk.PartitionStyle
        IsBoot = [bool]$Disk.IsBoot
        IsSystem = [bool]$Disk.IsSystem
        IsReadOnly = [bool]$Disk.IsReadOnly
        IsOffline = [bool]$Disk.IsOffline
        Partitions = @($Partitions | ForEach-Object {
                [pscustomobject]@{
                    StableId = [string]$_.StableId
                    OffsetBytes = [UInt64]$_.OffsetBytes
                    SizeBytes = [UInt64]$_.SizeBytes
                    Type = [string]$_.Type
                }
            })
    }
}

function Get-RecoveryRestoreTargetCandidates {
    <#
    .SYNOPSIS
    Read-only. Lists the disks that could be wiped and the Windows partitions
    that could be formatted for a restore, and why every other one is excluded.
    It never selects a target.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$Inventory,
        [Parameter(Mandatory)][string]$RepositoryDiskStableId,
        [Parameter(Mandatory)][string]$RepositoryPartitionStableId,
        [Parameter(Mandatory)][UInt64]$RequiredWindowsBytes,
        [Parameter(Mandatory)][Guid]$ImageSetId
    )
    $disks = @($Inventory.Disks)
    $partitions = @($Inventory.Partitions)
    $eligibleDisks = New-Object System.Collections.Generic.List[object]
    $excludedDisks = New-Object System.Collections.Generic.List[object]
    $eligiblePartitions = New-Object System.Collections.Generic.List[object]
    $excludedPartitions = New-Object System.Collections.Generic.List[object]

    foreach ($disk in $disks) {
        $number = Get-RecoveryRestorePrepValue $disk 'DiskNumber' '?'
        $name = [string](Get-RecoveryRestorePrepValue $disk 'FriendlyName' 'Disk')
        $size = [UInt64](Get-RecoveryRestorePrepValue $disk 'SizeBytes' 0)
        $description = 'Disk {0} {1} {2:N1} GiB' -f $number, $name, ($size / 1GB)
        $own = @($partitions | Where-Object { $_.DiskNumber -eq $disk.DiskNumber })
        $reason = ''
        if ([string]::IsNullOrWhiteSpace([string](Get-RecoveryRestorePrepValue $disk 'StableId' ''))) {
            $reason = 'it has no stable identity'
        }
        elseif ([string]$disk.StableId -ieq $RepositoryDiskStableId) {
            $reason = 'it holds the image repository'
        }
        elseif (@($own | Where-Object { [string](Get-RecoveryRestorePrepValue $_ 'FileSystemLabel' '') -ieq 'VTOYEFI' }).Count -gt 0) {
            $reason = 'it looks like Ventoy boot media'
        }
        else {
            $unsafe = Get-RecoveryRestoreUnsafeReason @($disk)
            if ($unsafe) { $reason = "not eligible: $unsafe" }
            elseif ($size -lt ($script:EfiPartitionBytes + $script:MsrPartitionBytes + $script:GptSlackBytes + $RequiredWindowsBytes)) {
                $reason = 'too small for this image (needs {0:N1} GiB)' -f
                    (($script:EfiPartitionBytes + $script:MsrPartitionBytes + $script:GptSlackBytes + $RequiredWindowsBytes) / 1GB)
            }
        }
        if ($reason) {
            $excludedDisks.Add([pscustomobject]@{ DiskNumber = $number; Description = $description; Reason = $reason })
            continue
        }
        $eligibleDisks.Add([pscustomobject]@{
                DiskNumber = $disk.DiskNumber
                StableId = [string]$disk.StableId
                Description = $description
                BusType = [string](Get-RecoveryRestorePrepValue $disk 'BusType' '')
                PartitionStyle = [string]$disk.PartitionStyle
                SerialNumber = [string](Get-RecoveryRestorePrepValue $disk 'SerialNumber' '')
                SizeBytes = $size
                Partitions = @($own | Sort-Object { [UInt64](Get-RecoveryRestorePrepValue $_ 'OffsetBytes' 0) } | ForEach-Object {
                        [pscustomobject]@{
                            PartitionNumber = $_.PartitionNumber
                            SizeBytes = [UInt64](Get-RecoveryRestorePrepValue $_ 'SizeBytes' 0)
                            Role = [string](Get-RecoveryRestorePrepValue $_ 'PartitionRole' '')
                            FileSystem = [string](Get-RecoveryRestorePrepValue $_ 'FileSystem' '')
                            Label = [string](Get-RecoveryRestorePrepValue $_ 'FileSystemLabel' '')
                            Root = Get-RecoveryRestoreDriveRoot $_
                        }
                    })
                Snapshot = New-RecoveryRestoreDiskSnapshot -Disk $disk -Partitions $own
                DesiredLayout = New-RecoveryRestoreWipeLayoutDocument -ImageSetId $ImageSetId -DiskSizeBytes $size
            })
    }

    foreach ($partition in $partitions) {
        if ($partition.PartitionRole -ne 'BasicData' -or $partition.FileSystem -ne 'NTFS') { continue }
        $disk = @($disks | Where-Object { $_.DiskNumber -eq $partition.DiskNumber })
        $where = 'Disk {0}, partition {1}' -f $partition.DiskNumber, $partition.PartitionNumber
        if ($disk.Count -ne 1) { continue }
        $reason = ''
        if ([string]$disk[0].PartitionStyle -ne 'GPT') { $reason = "the disk is $($disk[0].PartitionStyle), Restore needs GPT/UEFI" }
        elseif ([string]$partition.StableId -ieq $RepositoryPartitionStableId) { $reason = 'it holds the image repository' }
        elseif ([string]::IsNullOrWhiteSpace([string]$partition.StableId)) { $reason = 'it has no stable identity' }
        else {
            $unsafe = Get-RecoveryRestoreUnsafeReason @($disk[0], $partition)
            if ($unsafe) { $reason = "not eligible: $unsafe" }
            elseif ([UInt64](Get-RecoveryRestorePrepValue $partition 'SizeBytes' 0) -lt ($RequiredWindowsBytes + [UInt64]64MB)) {
                $reason = 'too small for this image (needs {0:N1} GiB)' -f (($RequiredWindowsBytes + [UInt64]64MB) / 1GB)
            }
        }
        $efi = @($partitions | Where-Object {
                $_.DiskNumber -eq $partition.DiskNumber -and $_.PartitionRole -eq 'EfiSystem' -and $_.FileSystem -eq 'FAT32'
            })
        if (-not $reason -and $efi.Count -eq 0 -and
            @($partitions | Where-Object { $_.DiskNumber -eq $partition.DiskNumber -and $_.PartitionRole -eq 'EfiSystem' }).Count -gt 0) {
            $reason = 'its existing EFI partition is not FAT32; it will not be reformatted automatically'
        }
        if ($reason) {
            $excludedPartitions.Add([pscustomobject]@{ Where = $where; Reason = $reason })
            continue
        }
        $eligiblePartitions.Add([pscustomobject]@{
                Where = $where
                Disk = $disk[0]
                Partition = $partition
                Root = Get-RecoveryRestoreDriveRoot $partition
                EfiPartitions = @($efi | ForEach-Object {
                        [pscustomobject]@{ Partition = $_; Root = Get-RecoveryRestoreDriveRoot $_ }
                    })
                EfiNeedsCreation = ($efi.Count -eq 0)
            })
    }
    return [pscustomobject][ordered]@{
        Disks = $eligibleDisks.ToArray()
        ExcludedDisks = $excludedDisks.ToArray()
        WindowsPartitions = $eligiblePartitions.ToArray()
        ExcludedPartitions = $excludedPartitions.ToArray()
    }
}

function Invoke-RecoveryPartitionReformatNative {
    param (
        [Parameter(Mandatory)][int]$DiskNumber,
        [Parameter(Mandatory)][int]$PartitionNumber,
        [Parameter(Mandatory)][string]$PartitionStableId,
        [Parameter(Mandatory)][string]$FileSystem,
        [Parameter(Mandatory)][string]$Label
    )
    $partition = Get-Partition -DiskNumber $DiskNumber -PartitionNumber $PartitionNumber -ErrorAction Stop
    $actual = ([string]$partition.Guid).Trim('{', '}')
    if (-not $actual.Equals($PartitionStableId.Trim('{', '}'), [StringComparison]::OrdinalIgnoreCase)) {
        throw 'The partition at that location is not the one that was confirmed.'
    }
    [void](Format-Volume -Partition $partition -FileSystem $FileSystem -NewFileSystemLabel $Label -Force -Confirm:$false -ErrorAction Stop)
}

function Invoke-RecoveryPartitionAccessPathAdd {
    param (
        [Parameter(Mandatory)][int]$DiskNumber,
        [Parameter(Mandatory)][int]$PartitionNumber,
        [Parameter(Mandatory)][string]$AccessPath
    )
    Add-PartitionAccessPath -DiskNumber $DiskNumber -PartitionNumber $PartitionNumber -AccessPath $AccessPath -ErrorAction Stop
}

function Get-RecoveryRestoreReformatTarget {
    # Fresh, complete revalidation by stable identity; returns the live records.
    param ([Parameter(Mandatory)][object]$Plan)
    $target = $Plan.Parameters.Target
    $inventory = Get-RecoveryStorageInventory
    $disks = @($inventory.Disks | Where-Object { [string]$_.StableId -ieq [string]$target.DiskStableId })
    $partitions = @($inventory.Partitions | Where-Object { [string]$_.StableId -ieq [string]$target.PartitionStableId })
    $repository = @($inventory.Partitions | Where-Object { [string]$_.StableId -ieq [string]$Plan.Parameters.RepositoryPartitionStableId })
    if ($disks.Count -ne 1 -or $partitions.Count -ne 1) { throw 'The selected disk or partition is absent or ambiguous.' }
    if ($repository.Count -ne 1) { throw 'The image repository partition is absent or ambiguous.' }
    $disk = $disks[0]
    $partition = $partitions[0]
    if ($partition.DiskNumber -ne $disk.DiskNumber) { throw 'The selected partition is no longer on the selected disk.' }
    if ([string]$repository[0].StableId -ieq [string]$partition.StableId) { throw 'The selected partition holds the image repository.' }
    $unsafe = Get-RecoveryRestoreUnsafeReason @($disk, $partition)
    if ($unsafe) { throw "The selected partition is unsafe at execution: $unsafe." }
    if ([string]$disk.PartitionStyle -ne 'GPT' -or $partition.PartitionRole -ne 'BasicData' -or $partition.FileSystem -ne 'NTFS') {
        throw 'The selected partition is no longer an NTFS Windows data partition on a GPT disk.'
    }
    if ([UInt64]$disk.SizeBytes -ne [UInt64]$target.DiskSizeBytes -or
            [UInt64]$partition.SizeBytes -ne [UInt64]$target.SizeBytes -or
            [UInt64]$partition.OffsetBytes -ne [UInt64]$target.OffsetBytes) {
        throw 'The selected disk or partition geometry changed after review.'
    }
    return [pscustomobject]@{ Disk = $disk; Partition = $partition }
}

function New-RecoveryWindowsPartitionReformatPlan {
    <#
    .SYNOPSIS
    Plans formatting one existing NTFS Windows partition. Nothing is changed.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][string]$TargetDiskStableId,
        [Parameter(Mandatory)][string]$TargetPartitionStableId,
        [Parameter(Mandatory)][string]$RepositoryDiskStableId,
        [Parameter(Mandatory)][string]$RepositoryPartitionStableId,
        [Parameter(Mandatory)][Guid]$ImageSetId,
        [Parameter(Mandatory)][ValidatePattern('^[a-z0-9][a-z0-9.-]+$')][string]$ProviderId,
        [Guid]$OperationId = [Guid]::NewGuid()
    )
    foreach ($identity in @($TargetDiskStableId, $TargetPartitionStableId)) {
        if ([string]::IsNullOrWhiteSpace($identity) -or $identity -match '^\d+$' -or $identity -match '^[A-Za-z]:?[\\/]?$') {
            throw 'Reformatting requires stable disk and partition identities, not numbers or drive letters.'
        }
    }
    $inventory = Get-RecoveryStorageInventory
    $disks = @($inventory.Disks | Where-Object { [string]$_.StableId -ieq $TargetDiskStableId })
    $partitions = @($inventory.Partitions | Where-Object { [string]$_.StableId -ieq $TargetPartitionStableId })
    if ($disks.Count -ne 1 -or $partitions.Count -ne 1) { throw 'The selected disk or partition is absent or ambiguous.' }
    $disk = $disks[0]
    $partition = $partitions[0]
    if ($partition.DiskNumber -ne $disk.DiskNumber) { throw 'The selected partition is not on the selected disk.' }
    if ($TargetPartitionStableId -ieq $RepositoryPartitionStableId) { throw 'The image repository partition cannot be reformatted.' }
    $unsafe = Get-RecoveryRestoreUnsafeReason @($disk, $partition)
    if ($unsafe) { throw "The selected partition is not eligible: $unsafe." }
    if ([string]$disk.PartitionStyle -ne 'GPT' -or $partition.PartitionRole -ne 'BasicData' -or $partition.FileSystem -ne 'NTFS') {
        throw 'Only an NTFS Windows data partition on a GPT disk can be reformatted for Restore.'
    }
    return New-RecoveryOperationPlan `
        -OperationId $OperationId `
        -OperationType 'ReformatWindowsPartition' `
        -IsMutating $true `
        -ProviderId $ProviderId `
        -Parameters @{
            RequiredConfirmation = "ERASE $TargetPartitionStableId"
            ImageSetId = $ImageSetId
            RepositoryDiskStableId = $RepositoryDiskStableId
            RepositoryPartitionStableId = $RepositoryPartitionStableId
            Target = [pscustomobject][ordered]@{
                DiskStableId = $TargetDiskStableId
                PartitionStableId = $TargetPartitionStableId
                DiskSizeBytes = [UInt64]$disk.SizeBytes
                SizeBytes = [UInt64]$partition.SizeBytes
                OffsetBytes = [UInt64]$partition.OffsetBytes
                FileSystem = 'NTFS'
                Label = 'Windows'
            }
            DestroysFilesOnPartition = $true
            DestroysAllExistingData = $false
        } `
        -PlannedMutations @([pscustomobject][ordered]@{
                Sequence = 1
                Action = 'FormatExistingWindowsPartition'
                Source = $null
                Target = $TargetPartitionStableId
                Effect = 'Erase every file on the partition and create a new empty NTFS file system.'
            }) `
        -Warnings @(
            'Every file on the selected partition will be erased. Other partitions are not changed.'
            'The partition is revalidated by stable identity immediately before formatting.'
        )
}

function Invoke-RecoveryWindowsPartitionReformat {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param (
        [Parameter(Mandatory)][object]$Plan,
        [Parameter(Mandatory)][object]$Challenge,
        [Parameter(Mandatory)][Guid]$ConfirmedPlanId,
        [Parameter(Mandatory)][AllowEmptyString()][string]$ConfirmationText
    )
    $partitionId = [string]$Plan.Parameters.Target.PartitionStableId
    $mutations = @($Plan.PlannedMutations)
    if ($Plan.SchemaId -ne 'winpe-recovery.operation-plan' -or $Plan.OperationType -ne 'ReformatWindowsPartition' -or
            -not $Plan.IsMutating -or $mutations.Count -ne 1 -or $mutations[0].Action -ne 'FormatExistingWindowsPartition' -or
            [string]$mutations[0].Target -ine $partitionId -or
            [string]$Plan.Parameters.RequiredConfirmation -cne "ERASE $partitionId" -or
            [string]$Plan.Parameters.Target.FileSystem -ne 'NTFS') {
        throw 'Reformatting requires an exact Windows partition reformat plan.'
    }
    [void](Test-RecoveryOperationConfirmation -OperationPlan $Plan -Challenge $Challenge `
            -ConfirmedPlanId $ConfirmedPlanId -ConfirmationText $ConfirmationText)
    $live = Get-RecoveryRestoreReformatTarget -Plan $Plan
    if (-not $PSCmdlet.ShouldProcess($partitionId, 'Erase the selected Windows partition and create a new NTFS file system')) {
        return [pscustomobject]@{ OperationId = $Plan.OperationId; Status = 'WhatIf' }
    }
    $journal = New-RecoveryOperationJournal -OperationPlan $Plan -ResumePolicy ReinspectRequired
    $journal = Add-RecoveryOperationCheckpoint -Journal $journal -Event OperationStarted
    try {
        $journal = Add-RecoveryOperationCheckpoint -Journal $journal -Event MutationStarted -MutationSequence 1
        Invoke-RecoveryPartitionReformatNative -DiskNumber ([int]$live.Disk.DiskNumber) `
            -PartitionNumber ([int]$live.Partition.PartitionNumber) -PartitionStableId $partitionId `
            -FileSystem 'NTFS' -Label ([string]$Plan.Parameters.Target.Label)
        $journal = Add-RecoveryOperationCheckpoint -Journal $journal -Event MutationCompleted -MutationSequence 1
        $after = @((Get-RecoveryStorageInventory).Partitions | Where-Object { [string]$_.StableId -ieq $partitionId })
        if ($after.Count -ne 1 -or $after[0].FileSystem -ne 'NTFS') {
            throw 'The partition did not report an NTFS file system after formatting.'
        }
        $journal = Add-RecoveryOperationCheckpoint -Journal $journal -Event OperationCompleted
        return New-RecoveryOperationResult -OperationId $Plan.OperationId -OperationType ReformatWindowsPartition `
            -Status Succeeded -ProviderId $Plan.ProviderId -Data ([pscustomobject]@{ Journal = $journal })
    }
    catch {
        if ($journal.State -eq 'Running') {
            $journal = Add-RecoveryOperationCheckpoint -Journal $journal -Event OperationFailed -ErrorCode 'Restore.ReformatFailed'
        }
        return New-RecoveryOperationResult -OperationId $Plan.OperationId -OperationType ReformatWindowsPartition `
            -Status Failed -ProviderId $Plan.ProviderId -Data ([pscustomobject]@{ Journal = $journal }) `
            -Errors @((New-RecoveryOperationError -Code 'Restore.ReformatFailed' -Category Storage `
                    -Stage ReformatWindowsPartition -Message 'Formatting the Windows partition failed; inspect it before retrying.' `
                    -TechnicalDetails $_.Exception.Message -ProviderId $Plan.ProviderId))
    }
}

function Set-RecoveryRestoreTargetAccessPaths {
    <#
    .SYNOPSIS
    Gives the Windows and EFI partitions of one Restore target a drive letter
    when they lack one. Only drive-letter paths change; no data is touched.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param (
        [Parameter(Mandatory)][string]$DiskStableId,
        [Parameter(Mandatory)][string]$WindowsPartitionStableId,
        [Parameter(Mandatory)][string]$SystemPartitionStableId
    )
    $inventory = Get-RecoveryStorageInventory
    $disks = @($inventory.Disks | Where-Object { [string]$_.StableId -ieq $DiskStableId })
    $windows = @($inventory.Partitions | Where-Object { [string]$_.StableId -ieq $WindowsPartitionStableId })
    $system = @($inventory.Partitions | Where-Object { [string]$_.StableId -ieq $SystemPartitionStableId })
    if ($disks.Count -ne 1 -or $windows.Count -ne 1 -or $system.Count -ne 1) {
        throw 'The target disk and partitions must each be present exactly once.'
    }
    if ($windows[0].DiskNumber -ne $disks[0].DiskNumber -or $system[0].DiskNumber -ne $disks[0].DiskNumber -or
            [string]$windows[0].StableId -ieq [string]$system[0].StableId) {
        throw 'The Windows and EFI partitions must be two partitions of the selected disk.'
    }
    $unsafe = Get-RecoveryRestoreUnsafeReason @($disks[0], $windows[0], $system[0])
    if ($unsafe) { throw "The target is not eligible: $unsafe." }
    if ($windows[0].PartitionRole -ne 'BasicData' -or $windows[0].FileSystem -ne 'NTFS' -or
            $system[0].PartitionRole -ne 'EfiSystem' -or $system[0].FileSystem -ne 'FAT32') {
        throw 'Drive letters are only assigned to an NTFS Windows partition and a FAT32 EFI partition.'
    }
    $used = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($letter in @('A', 'B', 'C', 'X')) { [void]$used.Add($letter) }
    foreach ($partition in @($inventory.Partitions)) {
        foreach ($path in @(Get-RecoveryRestorePrepValue $partition 'AccessPaths' @())) {
            if ([string]$path -match '^([A-Za-z]):\\$') { [void]$used.Add($Matches[1]) }
        }
    }
    try { foreach ($drive in [IO.DriveInfo]::GetDrives()) { [void]$used.Add($drive.Name.Substring(0, 1)) } } catch { }

    # Decide everything first so an ambiguous partition cannot leave the other one changed.
    $work = New-Object System.Collections.Generic.List[object]
    foreach ($item in @(
            @{ Partition = $system[0]; Preferred = 'S'; Name = 'EFI' }
            @{ Partition = $windows[0]; Preferred = 'W'; Name = 'Windows' }
        )) {
        $roots = @(@(Get-RecoveryRestorePrepValue $item.Partition 'AccessPaths' @()) | Where-Object { [string]$_ -match '^[A-Za-z]:\\$' })
        if ($roots.Count -gt 1) { throw "The $($item.Name) partition has several drive letters; keep exactly one." }
        if ($roots.Count -eq 0) { $work.Add($item) }
    }
    $assigned = New-Object System.Collections.Generic.List[string]
    foreach ($item in $work) {
        $letter = if (-not $used.Contains($item.Preferred)) { $item.Preferred } else {
            @(68..90 | ForEach-Object { [string][char]$_ } | Where-Object { -not $used.Contains($_) } | Select-Object -Last 1)[0]
        }
        if ([string]::IsNullOrWhiteSpace($letter)) { throw 'No free drive letter is available.' }
        if ($PSCmdlet.ShouldProcess("$($item.Name) partition", "Assign drive letter ${letter}:")) {
            Invoke-RecoveryPartitionAccessPathAdd -DiskNumber ([int]$item.Partition.DiskNumber) `
                -PartitionNumber ([int]$item.Partition.PartitionNumber) -AccessPath ($letter + ':\')
            [void]$used.Add($letter)
            $assigned.Add(('{0}: {1}:' -f $item.Name, $letter))
        }
    }    $fresh = Get-RecoveryStorageInventory
    $roots = foreach ($id in @($WindowsPartitionStableId, $SystemPartitionStableId)) {
        $match = @($fresh.Partitions | Where-Object { [string]$_.StableId -ieq $id })
        if ($match.Count -ne 1) { throw 'A target partition disappeared after drive letters were assigned.' }
        $root = Get-RecoveryRestoreDriveRoot $match[0]
        if (-not $root) { throw 'A target partition still has no single drive letter visible to the platform.' }
        $root
    }
    return [pscustomobject][ordered]@{
        WindowsRoot = [string]@($roots)[0]
        SystemRoot = [string]@($roots)[1]
        Assigned = $assigned.ToArray()
    }
}

Export-ModuleMember -Function @(
    'New-RecoveryRestoreWipeLayoutDocument'
    'Get-RecoveryRestoreTargetCandidates'
    'New-RecoveryWindowsPartitionReformatPlan'
    'Invoke-RecoveryWindowsPartitionReformat'
    'Set-RecoveryRestoreTargetAccessPaths'
    'New-RecoveryRestoreEfiPlan'
    'Invoke-RecoveryRestoreEfiPreparation'
)
