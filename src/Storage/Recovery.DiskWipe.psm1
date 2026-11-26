#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$srcRoot = Split-Path $PSScriptRoot -Parent
foreach ($module in @('Storage/Recovery.Storage.psd1', 'Core/Operations/Recovery.Core.psd1',
        'Core/Confirmation/Recovery.Confirmation.psd1', 'Core/Journaling/Recovery.Journaling.psd1')) {
    Import-Module (Join-Path $srcRoot $module) -ErrorAction Stop
}

function Get-DiskWipeValue {
    param([object]$Item, [string]$Name, [object]$Default = $null)
    if ($null -eq $Item) { return $Default }
    $property = $Item.PSObject.Properties[$Name]
    if ($null -eq $property) { return $Default }
    return $property.Value
}

function Get-DiskWipeUnsafeReason {
    param([object]$Disk, [object[]]$Partitions)
    foreach ($flag in @('IsBoot', 'IsSystem', 'IsOffline', 'IsReadOnly')) {
        $value = Get-DiskWipeValue $Disk $flag
        if ($value -isnot [bool]) { return "$flag is unknown" }
        if ($value) { return "$flag is set" }
    }
    if ((Get-DiskWipeValue $Disk 'BusType' '') -notin @('SATA', 'ATA', 'SAS', 'SCSI', 'RAID', 'NVMe')) {
        return 'USB, removable and unknown disk types are protected'
    }
    if ((Get-DiskWipeValue $Disk 'IdentityKind' '') -notin @('UniqueId', 'SerialNumber') -or
        [string]::IsNullOrWhiteSpace([string](Get-DiskWipeValue $Disk 'StableId' ''))) {
        return 'a persistent hardware identity is required'
    }
    if ((Get-DiskWipeValue $Disk 'AddressableForMutation' $false) -ne $true -or
        [UInt64](Get-DiskWipeValue $Disk 'SizeBytes' 0) -eq 0 -or
        (Get-DiskWipeValue $Disk 'LogicalSectorSize' 0) -notin @(512,4096)) { return 'disk geometry or addressing is unknown' }
    if ((Get-DiskWipeValue $Disk 'PartitionStyle' '') -notin @('GPT', 'MBR', 'RAW')) { return 'partition style is unknown' }
    if ((Get-DiskWipeValue $Disk 'HealthStatus' '') -ne 'Healthy') { return 'disk health is not healthy or is unknown' }
    $status = @(Get-DiskWipeValue $Disk 'OperationalStatus' @())
    if ($status.Count -eq 0 -or @($status | Where-Object { $_ -notin @('Online', 'OK') }).Count) { return 'disk operational status is unsafe or unknown' }
    if (@(Get-DiskWipeValue $Disk 'SafetyFlags' @()).Count) { return 'disk inventory has safety flags' }
    if (@(Get-DiskWipeValue $Disk 'ProtectedReasons' @()) -contains 'TechnicianDefined') { return 'disk is technician-protected' }
    $runtimeRoots = @($env:SystemDrive, [IO.Path]::GetPathRoot($PSScriptRoot)) | Where-Object { $_ -match '^[A-Za-z]:\\?$' } | ForEach-Object { $_.TrimEnd('\') }
    foreach ($partition in @($Partitions)) {
        if (@(Get-DiskWipeValue $partition 'ProtectedReasons' @()) -contains 'TechnicianDefined') { return 'a partition is technician-protected' }
        if ((Get-DiskWipeValue $partition 'FileSystemLabel' '') -in @('Ventoy', 'VTOYEFI')) { return 'Ventoy recovery media is protected' }
        foreach ($flag in @('IsBoot', 'IsSystem')) {
            $value = Get-DiskWipeValue $partition $flag
            if ($value -isnot [bool] -or $value) { return "a partition has $flag set or unknown" }
        }
        foreach ($path in @(Get-DiskWipeValue $partition 'AccessPaths' @())) {
            if ([string]$path -match '^[A-Za-z]:\\$' -and $runtimeRoots -contains ([string]$path).TrimEnd('\')) { return 'it holds the running recovery environment' }
        }
    }
    return ''
}

function Get-RecoveryDiskWipeTargets {
    [CmdletBinding()]
    param([object]$Inventory)
    if ($null -eq $Inventory) { $Inventory = Get-RecoveryStorageInventory }
    $eligible = New-Object 'System.Collections.Generic.List[object]'
    $excluded = New-Object 'System.Collections.Generic.List[object]'
    foreach ($disk in @($Inventory.Disks)) {
        $parts = @($Inventory.Partitions | Where-Object DiskNumber -eq $disk.DiskNumber)
        $reason = Get-DiskWipeUnsafeReason $disk $parts
        if (@($Inventory.Disks | Where-Object StableId -eq $disk.StableId).Count -ne 1 -or
            @($Inventory.Disks | Where-Object DiskNumber -eq $disk.DiskNumber).Count -ne 1) { $reason = 'disk identity is ambiguous' }
        $description = 'Disk {0}: {1}, {2:N1} GiB, {3}, serial {4}' -f $disk.DiskNumber, $disk.FriendlyName, ([UInt64]$disk.SizeBytes / 1GB), $disk.BusType, $disk.SerialNumber
        if ($reason) { $excluded.Add([pscustomobject]@{ Description=$description; Reason=$reason }); continue }
        $eligible.Add([pscustomobject]@{ StableId=[string]$disk.StableId; DiskNumber=[int]$disk.DiskNumber; Description=$description; PartitionCount=$parts.Count })
    }
    return [pscustomobject]@{ Disks=$eligible.ToArray(); ExcludedDisks=$excluded.ToArray() }
}

function Get-DiskWipeSnapshot {
    param([object]$Disk, [object[]]$Partitions)
    $hardware = [ordered]@{}
    foreach ($field in @('DiskNumber','UniqueId','SerialNumber','FriendlyName','BusType','SizeBytes','LogicalSectorSize','PhysicalSectorSize','DevicePath','Location')) {
        $hardware[$field] = Get-DiskWipeValue $Disk $field
    }
    return [pscustomobject][ordered]@{
        StableId=[string]$Disk.StableId
        Hardware=[pscustomobject]$hardware
        PartitionStyle=[string]$Disk.PartitionStyle
        Guid=Get-DiskWipeValue $Disk 'Guid' ''
        Partitions=@($Partitions | Sort-Object PartitionNumber | ForEach-Object {
            [pscustomobject][ordered]@{
                StableId=$_.StableId; PartitionNumber=$_.PartitionNumber; OffsetBytes=$_.OffsetBytes; SizeBytes=$_.SizeBytes
                FileSystem=Get-DiskWipeValue $_ 'FileSystem' ''; Label=Get-DiskWipeValue $_ 'FileSystemLabel' ''
                AccessPaths=@(Get-DiskWipeValue $_ 'AccessPaths' @())
                GptType=Get-DiskWipeValue $_ 'GptType' ''; MbrType=Get-DiskWipeValue $_ 'MbrType' ''
            }
        })
    }
}

function New-RecoveryDiskWipePlan {
    [CmdletBinding()]
    param([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$TargetDiskStableId,
        [object]$Inventory, [Guid]$OperationId=[Guid]::NewGuid())
    if ($null -eq $Inventory) { $Inventory=Get-RecoveryStorageInventory }
    $targets=Get-RecoveryDiskWipeTargets -Inventory $Inventory
    if (@($targets.Disks | Where-Object StableId -eq $TargetDiskStableId).Count -ne 1) { throw 'Select one eligible disk from a fresh disk list. No disk was changed.' }
    $disk=@($Inventory.Disks | Where-Object StableId -eq $TargetDiskStableId)[0]
    $parts=@($Inventory.Partitions | Where-Object DiskNumber -eq $disk.DiskNumber)
    $snapshot=Get-DiskWipeSnapshot $disk $parts
    $target='disk {0}, {1}, serial {2}' -f $disk.DiskNumber,$disk.FriendlyName,$disk.SerialNumber
    New-RecoveryOperationPlan -OperationId $OperationId -OperationType 'ClearDiskPartitions' -ProviderId 'storage.disk-clear' -IsMutating $true -Parameters @{
        Target=$snapshot; DestroysAllExistingData=$true; RequiredConfirmation='Y'; Mode='QuickPartitionClear'
    } -PlannedMutations @(
        [pscustomobject]@{ Sequence=1; Action='ClearPartitions'; Target=$target; Effect='Destroys the partition layout'; Description="Remove all partitions, including EFI, Windows, recovery and OEM partitions, from $target. Leave the disk uninitialized (RAW)." }
    ) -Warnings @('All existing volumes on this disk become inaccessible.','Quick clear removes partition information; it does not overwrite every sector or securely erase an SSD.','No new partitions are created. Select a restore workflow afterward.')
}

function Test-DiskWipeWinPE { Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT' }
function Get-DiskWipeNativeDisk { param([int]$Number) Get-Disk -Number $Number -ErrorAction Stop }
function Invoke-DiskWipeNativeClear {
    param([object]$Target)
    if (-not (Test-DiskWipeWinPE)) { throw 'Disk clearing requires WinPE.' }
    $native=@(Get-DiskWipeNativeDisk -Number $Target.Hardware.DiskNumber)
    if ($native.Count -ne 1) { throw 'Native target is ambiguous.' }
    $native=$native[0]
    foreach ($pair in @(@('Number','DiskNumber'),@('UniqueId','UniqueId'),@('SerialNumber','SerialNumber'),@('FriendlyName','FriendlyName'),@('Size','SizeBytes'),@('LogicalSectorSize','LogicalSectorSize'),@('PhysicalSectorSize','PhysicalSectorSize'),@('BusType','BusType'))) {
        if ([string]$native.($pair[0]) -cne [string]$Target.Hardware.($pair[1])) { throw ('The native disk no longer matches the reviewed hardware ({0}).' -f $pair[1]) }
    }
    foreach ($flag in @('IsBoot','IsSystem','IsOffline','IsReadOnly')) {
        if ($native.$flag -isnot [bool] -or $native.$flag) { throw "Native disk is unsafe: $flag." }
    }
    $ProgressPreference='SilentlyContinue'
    Clear-Disk -InputObject $native -RemoveData -RemoveOEM -Confirm:$false -ErrorAction Stop
}
function Invoke-DiskWipeRescan { param([int]$Number) Update-Disk -Number $Number -ErrorAction Stop }

function Invoke-RecoveryDiskWipe {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Plan, [Parameter(Mandatory)][object]$Challenge,
        [Parameter(Mandatory)][Guid]$ConfirmedPlanId, [Parameter(Mandatory)][string]$ConfirmationText)
    if ($Plan.OperationType -ne 'ClearDiskPartitions' -or $Plan.ProviderId -ne 'storage.disk-clear' -or $Plan.IsMutating -ne $true) { throw 'Unsupported disk clear plan.' }
    [void](Test-RecoveryOperationConfirmation -OperationPlan $Plan -Challenge $Challenge -ConfirmedPlanId $ConfirmedPlanId -ConfirmationText $ConfirmationText)
    if (-not (Test-DiskWipeWinPE)) { throw 'Disk clearing requires WinPE.' }
    $fresh=New-RecoveryDiskWipePlan -TargetDiskStableId $Plan.Parameters.Target.StableId -OperationId $Plan.OperationId
    foreach ($field in @('Parameters','PlannedMutations','Warnings')) {
        if ((ConvertTo-Json $fresh.$field -Depth 12 -Compress) -cne (ConvertTo-Json $Plan.$field -Depth 12 -Compress)) { throw 'The disk or reviewed clear plan changed. Review a fresh plan; nothing was cleared.' }
    }
    $target=$fresh.Parameters.Target
    $journal=New-RecoveryOperationJournal -OperationPlan $Plan -ResumePolicy ReinspectRequired
    $journal=Add-RecoveryOperationCheckpoint -Journal $journal -Event OperationStarted
    $started=$false
    try {
        Write-Progress -Id 73 -Activity 'Wipe Disk' -Status 'Clearing partition layout' -PercentComplete -1
        $journal=Add-RecoveryOperationCheckpoint -Journal $journal -Event MutationStarted -MutationSequence 1
        $alreadyEmpty=$target.PartitionStyle -eq 'RAW' -and @($target.Partitions).Count -eq 0
        if (-not $alreadyEmpty) {
            $started=$true
            Invoke-DiskWipeNativeClear -Target $target
        }
        Invoke-DiskWipeRescan -Number $target.Hardware.DiskNumber
        $after=Get-RecoveryStorageInventory
        $disks=@($after.Disks | Where-Object DiskNumber -eq $target.Hardware.DiskNumber)
        if ($disks.Count -ne 1) { throw 'Cleared disk could not be identified after rescan.' }
        $parts=@($after.Partitions | Where-Object DiskNumber -eq $target.Hardware.DiskNumber)
        $snapshot=Get-DiskWipeSnapshot $disks[0] $parts
        if ((ConvertTo-Json $snapshot.Hardware -Depth 4 -Compress) -cne (ConvertTo-Json $target.Hardware -Depth 4 -Compress) -or
            $snapshot.PartitionStyle -ne 'RAW' -or $parts.Count -ne 0) { throw 'Could not verify the same disk is RAW with no partitions.' }
        $journal=Add-RecoveryOperationCheckpoint -Journal $journal -Event MutationCompleted -MutationSequence 1
        $journal=Add-RecoveryOperationCheckpoint -Journal $journal -Event OperationCompleted
        return [pscustomobject]@{ TargetDiskNumber=$target.Hardware.DiskNumber; AlreadyEmpty=$alreadyEmpty; PartitionStyle='RAW'; PartitionCount=0; Verified=$true; Journal=$journal }
    } catch {
        if ($journal.State -eq 'Running') { $journal=Add-RecoveryOperationCheckpoint -Journal $journal -Event OperationFailed -ErrorCode 'DiskClear.Failed' }
        $message=$_.Exception.Message
        if ($started) { $message='Disk clearing may have changed the selected disk. Reinspect it before retrying. ' + $message }
        $failure=[InvalidOperationException]::new($message,$_.Exception)
        $failure.Data['RecoveryJournal']=$journal
        $failure.Data['TargetMutationStarted']=$started
        throw $failure
    } finally { Write-Progress -Id 73 -Activity 'Wipe Disk' -Completed }
}

Export-ModuleMember -Function @('Get-RecoveryDiskWipeTargets','New-RecoveryDiskWipePlan','Invoke-RecoveryDiskWipe')
