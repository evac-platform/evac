#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
foreach ($module in @('Storage/Prime.Storage.psd1', 'Core/Operations/Prime.Core.psd1',
        'Core/Confirmation/Prime.Confirmation.psd1')) {
    Import-Module (Join-Path (Split-Path $PSScriptRoot -Parent) $module) -ErrorAction Stop
}

function Get-PrimeVhdxCaptureInventory {
    # Detailed discovery is read-only, including BitLocker assessment.
    Get-PrimeStorageInventory -IncludeProtectionAssessment
}

function Get-PrimeVhdxDisk {
    param($Inventory, [string]$StableId)
    $matches = @($Inventory.Disks | Where-Object StableId -eq $StableId)
    if ([string]::IsNullOrWhiteSpace($StableId) -or $matches.Count -ne 1) { throw 'A unique, explicitly selected disk stable identity is required.' }
    $disk = $matches[0]
    [int]$number = -1
    if (-not [int]::TryParse([string]$disk.DiskNumber, [ref]$number) -or $number -lt 0 -or
            @($Inventory.Disks | Where-Object DiskNumber -eq $number).Count -ne 1) { throw 'Disk number is missing or ambiguous.' }
    return $disk
}

function Get-PrimeVhdxLayout {
    param($Inventory, $Disk)
    @($Inventory.Partitions | Where-Object DiskNumber -eq $Disk.DiskNumber | Sort-Object OffsetBytes | ForEach-Object {
        [pscustomobject][ordered]@{
            StableId=[string]$_.StableId; PartitionNumber=$_.PartitionNumber
            OffsetBytes=[UInt64]$_.OffsetBytes; SizeBytes=[UInt64]$_.SizeBytes
            GptType=[string]$_.GptType; MbrType=[string]$_.MbrType
            IsActive=$_.IsActive
        }
    })
}

function Assert-PrimeVhdxPath {
    param([string]$Path)
    $full = [IO.Path]::GetFullPath($Path)
    if ($full -notmatch '^[A-Za-z]:\\' -or $full.Substring(2) -match ':' -or $Path -match '[*?]') {
        throw 'VHDX output requires a full local path on an explicitly selected NTFS partition.'
    }
    $probe = $full
    while ($probe) {
        if (Test-Path -LiteralPath $probe) {
            $item = Get-Item -LiteralPath $probe -Force
            if (-not $item.PSIsContainer -or ($item.Attributes -band
                    ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Compressed -bor [IO.FileAttributes]::Encrypted))) {
                throw 'Output ancestors must be ordinary, uncompressed, non-EFS directories without redirects.'
            }
        }
        $parent = [IO.Path]::GetDirectoryName($probe.TrimEnd('\'))
        if ($parent -eq $probe) { break }
        $probe = $parent
    }
    return $full.TrimEnd('\')
}

function Assert-PrimeVhdxPathOwner {
    param([string]$Root, $Inventory, [string]$PartitionStableId)
    $owners = @(@(foreach ($partition in $Inventory.Partitions) {
        foreach ($accessPath in @($partition.AccessPaths)) {
            if (-not [string]::IsNullOrWhiteSpace([string]$accessPath)) {
                $prefix = ([string]$accessPath).TrimEnd('\')
                if ($Root -ieq $prefix -or $Root.StartsWith($prefix+'\', [StringComparison]::OrdinalIgnoreCase)) {
                    [pscustomobject]@{Partition=$partition;Length=$prefix.Length}
                }
            }
        }
    }) | Sort-Object Length -Descending)
    if ($owners.Count -eq 0) { throw 'Output path is not bound to an inventoried partition access path.' }
    $longest = @($owners | Where-Object Length -eq $owners[0].Length)
    if (@($longest | Where-Object {$_.Partition.StableId -ne $PartitionStableId}).Count -gt 0) { throw 'Output path does not belong uniquely to the selected destination partition.' }
}

function Assert-PrimeVhdxDestination {
    param($Parameters)
    $inventory = Get-PrimeStorageInventory
    $disk = Get-PrimeVhdxDisk $inventory $Parameters.DestinationDiskStableId
    $partitions = @($inventory.Partitions | Where-Object StableId -eq $Parameters.DestinationPartitionStableId)
    if ($partitions.Count -ne 1) { throw 'Selected destination partition is unavailable or ambiguous.' }
    $partition = $partitions[0]
    if ($partition.DiskNumber -ne $disk.DiskNumber -or $partition.ParentDiskStableId -ne $disk.StableId -or
            $disk.IsOffline -ne $false -or $disk.IsReadOnly -ne $false -or $disk.HealthStatus -ne 'Healthy' -or
            $partition.IsReadOnly -ne $false -or $partition.FileSystem -ne 'NTFS' -or $partition.VolumeHealthStatus -ne 'Healthy') { throw 'Selected destination changed or became unavailable.' }
    foreach ($field in @('UniqueId','Guid','SerialNumber','SizeBytes')) {
        if ([string]$disk.$field -cne [string]$Parameters.DestinationBinding.$field) { throw 'Destination disk identity/geometry changed.' }
    }
    if ([UInt64]$partition.OffsetBytes -ne $Parameters.DestinationBinding.PartitionOffsetBytes -or
            [UInt64]$partition.SizeBytes -ne $Parameters.DestinationBinding.PartitionSizeBytes) { throw 'Destination partition layout changed.' }
    [void](Assert-PrimeVhdxPath $Parameters.DestinationRoot)
    Assert-PrimeVhdxPathOwner $Parameters.DestinationRoot $inventory $Parameters.DestinationPartitionStableId
}

function Test-PrimeVhdxPlainNtfsSystemPartition {
    param($Disk, $Partition)
    $fresh=Get-PrimeStorageInventory
    $current=Get-PrimeVhdxDisk $fresh $Disk.StableId
    foreach($field in @('UniqueId','Guid','SerialNumber','SizeBytes','LogicalSectorSize','PhysicalSectorSize')) {
        if ([string]$current.$field -cne [string]$Disk.$field) { throw 'Source identity changed before read-only NTFS header assessment.' }
    }
    $parts=@($fresh.Partitions | Where-Object { $_.DiskNumber -eq $current.DiskNumber -and $_.StableId -eq $Partition.StableId })
    if ($current.IsBoot -ne $false -or $current.IsSystem -ne $false -or $parts.Count -ne 1 -or
            $parts[0].OffsetBytes -ne $Partition.OffsetBytes -or $parts[0].SizeBytes -ne $Partition.SizeBytes) { throw 'Source partition binding changed before NTFS header assessment.' }
    Initialize-PrimeVhdxNative
    [Prime.Vhdx.Probe]::ReadPlainNtfsHeader(('\\.\PhysicalDrive'+$current.DiskNumber),[long]$Partition.OffsetBytes,[uint32]$current.LogicalSectorSize)
}

function Get-PrimeVhdxSparseMap {
    param($Disk, $Inventory)
    if ($Disk.IsOffline -ne $false) { throw 'Used-space capture needs an online source for NTFS allocation discovery.' }
    Initialize-PrimeVhdxNative
    $maps = @(
        foreach ($partition in ($Inventory.Partitions | Where-Object {
            $_.DiskNumber -eq $Disk.DiskNumber -and $_.ParentDiskStableId -eq $Disk.StableId -and $_.FileSystem -eq 'NTFS'
        } | Sort-Object OffsetBytes)) {
            $paths = @($partition.AccessPaths | Where-Object { $_ -match '^\\\\\?\\Volume\{[a-fA-F0-9-]{36}\}\\?$' } | Select-Object -Unique)
            if ($paths.Count -gt 1) { throw 'Ambiguous NTFS volume identity for used-space capture.' }
            if ($paths.Count -eq 1) {
                [Prime.Vhdx.NtfsAllocation]::ReadMap($paths[0], $Disk.DiskNumber, $partition.OffsetBytes, $partition.SizeBytes, $Disk.LogicalSectorSize)
            }
        }
    )
    if ($maps.Count -eq 0) { throw 'Used-space capture needs at least one accessible NTFS volume on each source disk.' }
    ConvertTo-PrimeVhdxSparseMap $Disk $maps
}
function ConvertTo-PrimeVhdxSparseMap {
    param($Disk, $Maps)
    $ranges = [Prime.Vhdx.SparseWriter]::PreserveDisk($Disk.SizeBytes, $Disk.LogicalSectorSize, $Maps)
    [pscustomobject]@{
        Ranges=$ranges
        Sha256=[Prime.Vhdx.SparseWriter]::MapSha256($ranges)
        PayloadBytes=[UInt64][Prime.Vhdx.SparseWriter]::PayloadBytes($Disk.SizeBytes, $Disk.LogicalSectorSize, $ranges)
    }
}

function New-PrimeVhdxCapturePlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string[]]$SourceDiskStableId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DestinationDiskStableId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DestinationPartitionStableId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DestinationRoot,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Name,
        [ValidateSet('WholeDisk','UsedSpace','UsedSpaceOffline')][string]$Mode = 'WholeDisk',
        [Guid]$OperationId = [Guid]::NewGuid(),
        [object]$Inventory = (Get-PrimeVhdxCaptureInventory)
    )
    if ($SourceDiskStableId.Count -gt 32 -or @($SourceDiskStableId | Select-Object -Unique).Count -ne $SourceDiskStableId.Count) {
        throw 'Select one to 32 distinct source disk identities.'
    }
    if ($OperationId -eq [Guid]::Empty -or $Name.Length -gt 120 -or $Name -match '[\x00-\x1f]') { throw 'Capture name or operation identity is invalid.' }
    $destinationDisk = Get-PrimeVhdxDisk $Inventory $DestinationDiskStableId
    $destinations = @($Inventory.Partitions | Where-Object StableId -eq $DestinationPartitionStableId)
    if ($destinations.Count -ne 1) { throw 'Select one destination partition by its stable identity.' }
    $destination = $destinations[0]
    if ($destination.ParentDiskStableId -ne $DestinationDiskStableId -or $destination.DiskNumber -ne $destinationDisk.DiskNumber -or
            $destination.FileSystem -ne 'NTFS' -or $destination.IsReadOnly -ne $false -or
            $destinationDisk.IsReadOnly -ne $false -or $destinationDisk.IsOffline -ne $false -or
            $destinationDisk.HealthStatus -ne 'Healthy' -or $destination.VolumeHealthStatus -ne 'Healthy' -or
            @($destinationDisk.OperationalStatus | Where-Object { $_ -notin @('Online','OK') }).Count -gt 0 -or
            @($destinationDisk.OperationalStatus).Count -eq 0 -or
            @($destination.VolumeOperationalStatus | Where-Object { $_ -ne 'OK' }).Count -gt 0 -or
            @($destination.VolumeOperationalStatus).Count -eq 0) { throw 'Destination must be an identified, healthy, online, writable NTFS partition.' }
    $root = Assert-PrimeVhdxPath $DestinationRoot
    # Check the longest matching inventoried mount point; do not infer disk identity from a letter.
    Assert-PrimeVhdxPathOwner $root $Inventory $DestinationPartitionStableId
    $sources = @(); [UInt64]$required = 0
    foreach ($id in $SourceDiskStableId) {
        $disk = Get-PrimeVhdxDisk $Inventory $id
        if ($id -eq $DestinationDiskStableId) { throw 'Source and destination must be different disks.' }
        if ($disk.IsBoot -ne $false -or $disk.IsSystem -ne $false -or
                $disk.IsOffline -notin @($true,$false) -or $disk.IsReadOnly -notin @($true,$false) -or
                $disk.HealthStatus -ne 'Healthy' -or $disk.PartitionStyle -notin @('GPT','MBR') -or
                $disk.BusType -notin @('USB','SATA','ATA','NVMe','SAS','SCSI','RAID','SD','MMC','1394','File Backed Virtual') -or
                @($disk.ProtectedReasons | Where-Object {$_ -in @('TechnicianDefined','RunningOperatingSystem')}).Count -gt 0) {
            throw 'Source must be an identified, healthy, basic GPT/MBR disk outside the running OS, without technician protection.'
        }
        if ([UInt64]$disk.SizeBytes -lt 3MB -or [UInt64]$disk.SizeBytes -gt 64TB -or
                $disk.LogicalSectorSize -notin @(512,4096) -or $disk.PhysicalSectorSize -notin @(512,4096) -or
                ([UInt64]$disk.SizeBytes % [UInt64]$disk.LogicalSectorSize) -ne 0) { throw 'Source capacity or sector geometry is unsupported.' }
        if ($Mode -eq 'UsedSpaceOffline' -and $disk.LogicalSectorSize -ne 512) {
            throw 'The offline used-space metadata reader currently requires 512-byte logical sectors.'
        }
        $partitions = @($Inventory.Partitions | Where-Object DiskNumber -eq $disk.DiskNumber)
        if ($partitions.Count -eq 0) { throw 'Source partition layout is unavailable; no state is changed during planning.' }
        $plainSystemOffsets=@()
        foreach ($partition in $partitions) {
            if ($partition.TechnicianProtected -eq $true -or [string]$partition.MbrType -in @('66','0x42') -or
                    ([string]$partition.GptType).Trim('{}') -in @('5808c8aa-7e8f-42e0-85d2-e1e90434cfb3','af9b60a0-1431-4f62-bc68-3311714a69ad','e75caf8f-f680-4cee-afa3-b001e56efc2d')) {
                throw 'Dynamic, Storage Spaces, and technician-protected partitions are unsupported.'
            }
            if ($null -ne $partition.BitLockerAssessment -and $partition.BitLockerAssessment.Status -in @('EncryptedLocked','EncryptedUnlocked','ProtectionSuspended')) {
                throw 'Encrypted source partitions are unsupported, including FAT data and suspended protection.'
            }
            $needsEncryptionAssessment = $partition.FileSystem -in @('NTFS','ReFS') -or
                ($partition.FileSystem -in @('FAT','FAT32') -and $partition.PartitionRole -ne 'EfiSystem')
            if ($needsEncryptionAssessment -and
                    ($null -eq $partition.BitLockerAssessment -or $partition.BitLockerAssessment.Status -ne 'NotEncrypted')) {
                # BitLocker's WMI class omits non-encryptable WinRE/system
                # partitions. Accept only positively identified plain NTFS there,
                # never a failed/unknown/known-encrypted assessment or data volume.
                $omittedSystem = $partition.FileSystem -eq 'NTFS' -and $null -ne $partition.BitLockerAssessment -and
                    $partition.BitLockerAssessment.Status -eq 'Unsupported' -and
                    ($partition.PartitionRole -eq 'WindowsRecovery' -or $partition.IsActive -eq $true)
                if (-not $omittedSystem -or -not (Test-PrimeVhdxPlainNtfsSystemPartition $disk $partition)) {
                    throw 'Every source data/recovery volume needs a successful NotEncrypted assessment or a validated plain NTFS system/recovery header; suspended protection is still encrypted.'
                }
                $plainSystemOffsets += [UInt64]$partition.OffsetBytes
            }
            if ($partition.FileSystem -notin @('NTFS','ReFS','FAT','FAT32') -and $partition.PartitionRole -ne 'MicrosoftReserved') {
                throw 'Unknown, inaccessible, or unsupported source filesystem; encrypted sources are unsupported.'
            }
        }
        $layout = @(Get-PrimeVhdxLayout $Inventory $disk)
        [UInt64]$previousEnd = 0
        foreach ($partition in $layout) {
            if ($partition.OffsetBytes -lt $previousEnd -or $partition.SizeBytes -eq 0 -or
                    $partition.OffsetBytes -ge [UInt64]$disk.SizeBytes -or $partition.SizeBytes -gt ([UInt64]$disk.SizeBytes-$partition.OffsetBytes)) {
                throw 'Source partition bounds overlap or exceed the disk.'
            }
            $previousEnd = $partition.OffsetBytes + $partition.SizeBytes
        }
        $boot = if ($disk.PartitionStyle -eq 'GPT' -and @($partitions | Where-Object PartitionRole -eq 'EfiSystem').Count -gt 0) { 'UEFI-Generation2' }
            elseif ($disk.PartitionStyle -eq 'MBR' -and @($partitions | Where-Object IsActive -eq $true).Count -gt 0) { 'BIOS-Generation1' } else { 'DataOrUnknown' }
        if ($boot -eq 'BIOS-Generation1' -and $disk.LogicalSectorSize -ne 512) { throw 'Hyper-V Generation 1 boot capture requires 512-byte logical sectors.' }
        $sources += [pscustomobject][ordered]@{
            StableId=[string]$disk.StableId; UniqueId=[string]$disk.UniqueId; Guid=[string]$disk.Guid
            SerialNumber=[string]$disk.SerialNumber; SizeBytes=[UInt64]$disk.SizeBytes
            LogicalSectorSize=[uint32]$disk.LogicalSectorSize; PhysicalSectorSize=[uint32]$disk.PhysicalSectorSize
            PartitionStyle=[string]$disk.PartitionStyle; BusType=[string]$disk.BusType
            OriginalIsOffline=[bool]$disk.IsOffline; OriginalIsReadOnly=[bool]$disk.IsReadOnly
            BootRecommendation=$boot; Partitions=$layout
            PlainNtfsSystemPartitionOffsets=$plainSystemOffsets
            FileName=('disk-{0:D3}.vhdx' -f ($sources.Count+1))
        }
        $payloadBytes = [UInt64]$disk.SizeBytes
        if ($Mode -in @('UsedSpace','UsedSpaceOffline')) {
            $sparse = Get-PrimeVhdxSparseMap $disk $Inventory
            $sources[-1] | Add-Member -NotePropertyMembers ([ordered]@{
                SparseMapSha256=$sparse.Sha256; SparsePayloadBytes=$sparse.PayloadBytes
            })
            $payloadBytes = $sparse.PayloadBytes
        }
        $onePercentBytes = [UInt64][Math]::Ceiling([double]$payloadBytes * 0.01)
        $reserveBytes = [Math]::Max([UInt64]1GB, $onePercentBytes)
        $required += $payloadBytes + $reserveBytes
    }
    if ($null -eq $destination.SizeRemainingBytes -or [UInt64]$destination.SizeRemainingBytes -lt $required) {
        $requiredText = '{0} bytes ({1:N1} GiB)' -f $required, ($required / 1GB)
        $availableText = if ($null -eq $destination.SizeRemainingBytes) {
            'free space could not be read from the destination volume'
        }
        else {
            '{0} bytes ({1:N1} GiB) free' -f [UInt64]$destination.SizeRemainingBytes, ([UInt64]$destination.SizeRemainingBytes / 1GB)
        }
        throw "Insufficient known destination free space for $Mode capture. Required: $requiredText, including reserve; available: $availableText."
    }
    $suffix = $OperationId.ToString('D')
    $staging = Join-Path ($root+'\') ('.vhdx-'+$suffix+'.partial')
    $final = Join-Path ($root+'\') ('VhdxCapture-'+$suffix)
    if ((Test-Path -LiteralPath $staging) -or (Test-Path -LiteralPath $final)) { throw 'Capture staging/final paths must be new; overwrite and resume are unsupported.' }
    $parameters = @{
        Name=$Name; Sources=$sources; DestinationDiskStableId=$DestinationDiskStableId
        DestinationPartitionStableId=$DestinationPartitionStableId; DestinationRoot=$root
        DestinationBinding=[pscustomobject][ordered]@{
            UniqueId=[string]$destinationDisk.UniqueId;Guid=[string]$destinationDisk.Guid
            SerialNumber=[string]$destinationDisk.SerialNumber;SizeBytes=[UInt64]$destinationDisk.SizeBytes
            PartitionOffsetBytes=[UInt64]$destination.OffsetBytes;PartitionSizeBytes=[UInt64]$destination.SizeBytes
        }
        StagingPath=$staging; FinalPath=$final; RequiredFreeBytes=$required
        RequiredConfirmation='Y'
    }
    $prepare = 'Temporarily make every explicitly selected source read-only and offline; no partition or filesystem edits.'
    $verify = 'Create one new VHDX per source, attach images read-only without drive letters, compare every logical byte and SHA-256; then detach.'
    $contentWarning = 'Raw copies can include deleted-space contents.'
    if ($Mode -in @('UsedSpace','UsedSpaceOffline')) {
        $parameters.Mode = $Mode
        $prepare = 'Temporarily make each selected source read-only, recheck its NTFS allocation map, then take it offline.'
        $verify = 'Write one new dynamic VHDX per source. Attach each image read-only, compare preserved bytes and require zeros in omitted NTFS ranges, then detach.'
        $contentWarning = 'Used-space capture retains disk capacity and layout. Omitted NTFS free clusters read as zeros. Other regions are copied in full and may contain deleted data.'
    }
    if ($Mode -eq 'UsedSpaceOffline') {
        $prepare = 'Temporarily lock all selected source volumes, recheck the NTFS allocation map under those locks, take the source disk offline, then release the locks. The disk stays offline through capture and read-back; restore original flags afterward.'
    }
    New-PrimeOperationPlan -OperationId $OperationId -OperationType CaptureWholeDisksVhdx -IsMutating $true -ProviderId microsoft.virtdisk -Parameters $parameters -PlannedMutations @(
        [pscustomobject]@{Sequence=1;Action='PrepareSources';Description=$prepare}
        [pscustomobject]@{Sequence=2;Action='CaptureAndVerify';Description=$verify}
        [pscustomobject]@{Sequence=3;Action='RestoreSourceFlags';Description='Restore each selected source disk to its exact original offline/read-only flags.'}
        [pscustomobject]@{Sequence=4;Action='PublishCaptureSet';Description='Hash VHDX files, write verification/provenance metadata, and rename staging to final only when all disks verify and source flags restore. Retain staging on failure.'}
    ) -Warnings @('Cleanly shut down Windows and applications before booting WinPE. This is offline capture, without VSS or live-server consistency.',
        ('Select every OS and application-data disk explicitly. Disks not selected are not captured. ' + $contentWarning),
        'No Sysprep, resizing, encryption, VM creation, or boot repair is performed. First VM boot must use an isolated network; validate Windows plus the applications and data before cutover.')
}

function Test-PrimeVhdxWinPE { Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT' }
function Initialize-PrimeVhdxNative {
    if (-not ('Prime.Vhdx.CloneJob' -as [type])) {
        $sources = @('VhdxNative.cs', 'VhdxNtfsAllocation.cs', 'VhdxSparseWriter.cs') |
            ForEach-Object { Join-Path $PSScriptRoot $_ }
        Add-Type -Path $sources -ErrorAction Stop
    }
}
function Assert-PrimeVhdxSourceIdentity {
    param($Source, $Inventory)
    $disk = Get-PrimeVhdxDisk $Inventory $Source.StableId
    foreach ($field in @('UniqueId','Guid','SerialNumber','SizeBytes','LogicalSectorSize','PhysicalSectorSize','PartitionStyle','BusType')) {
        if ([string]$disk.$field -cne [string]$Source.$field) { throw "Selected source identity/geometry changed: $field." }
    }
    if ($disk.IsBoot -ne $false -or $disk.IsSystem -ne $false -or 'TechnicianDefined' -in @($disk.ProtectedReasons)) { throw 'Selected source now hosts the running environment or is protected.' }
    if ((ConvertTo-Json @(Get-PrimeVhdxLayout $Inventory $disk) -Depth 12 -Compress) -cne
            (ConvertTo-Json @($Source.Partitions) -Depth 12 -Compress)) { throw 'Selected source partition layout changed.' }
    return $disk
}
function Set-PrimeVhdxDiskFlag {
    # Names the exact flag change in any failure, because Windows reports only a
    # generic reason (for example "Operation not supported on a critical disk.").
    param($Disk, [ValidateSet('IsOffline','IsReadOnly')][string]$Flag, [bool]$Value)
    try {
        if ($Flag -eq 'IsOffline') { Set-Disk -Number $Disk.DiskNumber -IsOffline $Value -ErrorAction Stop }
        else { Set-Disk -Number $Disk.DiskNumber -IsReadOnly $Value -ErrorAction Stop }
    } catch {
        throw ('Setting disk '+$Disk.DiskNumber+' '+$Flag+' to '+$Value+' (was IsOffline='+$Disk.IsOffline+', IsReadOnly='+$Disk.IsReadOnly+') failed: '+$_.Exception.Message)
    }
}
function Set-PrimeVhdxSourceFlags {
    param($Source, [bool]$IsOffline, [bool]$IsReadOnly)
    # Fresh identity resolution immediately before EACH storage state mutation.
    $disk = Assert-PrimeVhdxSourceIdentity $Source (Get-PrimeStorageInventory)
    if ($IsReadOnly -and $disk.IsReadOnly -ne $true) {
        Set-PrimeVhdxDiskFlag $disk 'IsReadOnly' $true
    }
    $disk = Assert-PrimeVhdxSourceIdentity $Source (Get-PrimeStorageInventory)
    if ($disk.IsOffline -ne $IsOffline) { Set-PrimeVhdxDiskFlag $disk 'IsOffline' $IsOffline }
    $disk = Assert-PrimeVhdxSourceIdentity $Source (Get-PrimeStorageInventory)
    if ($disk.IsReadOnly -ne $IsReadOnly) { Set-PrimeVhdxDiskFlag $disk 'IsReadOnly' $IsReadOnly }
    $disk = Assert-PrimeVhdxSourceIdentity $Source (Get-PrimeStorageInventory)
    if ($disk.IsOffline -ne $IsOffline -or $disk.IsReadOnly -ne $IsReadOnly) { throw 'Disk flags did not reach their requested state.' }
}
function Test-PrimeVhdxCriticalDiskRefusal {
    # Windows refuses attribute changes on a disk it considers critical, such as a
    # machine's own boot drive (storage error 41009).
    param($ErrorRecord)
    return ($ErrorRecord.Exception.Message -match 'critical disk|\b41009\b')
}
function New-PrimeVhdxSourceVolumeLock { [Prime.Vhdx.SourceVolumeLock]::new() }
function Protect-PrimeVhdxOfflineSource {
    param($Source)
    $locks = New-Object 'System.Collections.Generic.List[object]'
    $bindings = New-Object 'System.Collections.Generic.List[object]'
    try {
        $inventory = Get-PrimeStorageInventory
        $disk = Assert-PrimeVhdxSourceIdentity $Source $inventory
        if ($disk.IsOffline -ne $false) { throw 'Used-space offline capture requires an online source for locked allocation discovery.' }
        foreach ($partition in @($inventory.Partitions | Where-Object {
            $_.DiskNumber -eq $disk.DiskNumber -and $_.ParentDiskStableId -eq $Source.StableId -and $_.PartitionRole -ne 'MicrosoftReserved'
        } | Sort-Object OffsetBytes)) {
            $fresh = Get-PrimeStorageInventory
            $disk = Assert-PrimeVhdxSourceIdentity $Source $fresh
            $paths = @($partition.AccessPaths | Where-Object { $_ -match '^\\\\\?\\Volume\{[a-fA-F0-9-]{36}\}\\?$' } | Select-Object -Unique)
            if ($paths.Count -ne 1) { throw 'Each source filesystem needs one discovered volume GUID for offline capture.' }
            $binding = @($fresh.Partitions | Where-Object {
                $_.StableId -eq $partition.StableId -and $_.ParentDiskStableId -eq $Source.StableId -and
                $_.OffsetBytes -eq $partition.OffsetBytes -and $_.SizeBytes -eq $partition.SizeBytes -and $paths[0] -in @($_.AccessPaths)
            })
            if ($binding.Count -ne 1) { throw 'Source volume binding changed before lock.' }
            $guard = New-PrimeVhdxSourceVolumeLock
            $locks.Add($guard)
            $guard.Acquire($paths[0], [uint32]$disk.DiskNumber, [long]$partition.OffsetBytes, [long]$partition.SizeBytes, [uint32]$disk.LogicalSectorSize)
            $bindings.Add([pscustomobject]@{Guard=$guard;FileSystem=$partition.FileSystem})
        }
        $maps = @($bindings | Where-Object FileSystem -eq 'NTFS' | ForEach-Object { $_.Guard.ReadMap() })
        if ($maps.Count -eq 0) { throw 'Offline used-space capture needs a locked NTFS allocation map.' }
        $map = ConvertTo-PrimeVhdxSparseMap $disk $maps
        if ($map.Sha256 -cne $Source.SparseMapSha256 -or $map.PayloadBytes -ne $Source.SparsePayloadBytes) {
            throw 'NTFS allocation changed after review. No image was written. Review a fresh plan.'
        }
        $disk = Assert-PrimeVhdxSourceIdentity $Source (Get-PrimeStorageInventory)
        # Deliberately independent of IsReadOnly: the laptop accepts offline
        # even though its Storage provider refuses read-only with 41009.
        Set-PrimeVhdxDiskFlag $disk 'IsOffline' $true
        $disk = Assert-PrimeVhdxSourceIdentity $Source (Get-PrimeStorageInventory)
        if ($disk.IsOffline -ne $true -or $disk.IsReadOnly -ne $Source.OriginalIsReadOnly) { throw 'Source did not reach the reviewed offline state.' }
    } finally {
        for ($i=$locks.Count-1; $i -ge 0; $i--) { $locks[$i].Dispose() }
    }
    $disk = Assert-PrimeVhdxSourceIdentity $Source (Get-PrimeStorageInventory)
    if ($disk.IsOffline -ne $true -or $disk.IsReadOnly -ne $Source.OriginalIsReadOnly) { throw 'Source protection changed after releasing volume locks.' }
    [pscustomobject]@{IsOffline=$true;IsReadOnly=[bool]$disk.IsReadOnly;WindowsRefusal=$null;SparseMap=$map}
}
function Protect-PrimeVhdxSource {
    # Best-effort quiescing. Sources are cleanly powered-down machines and the full
    # read-back comparison rejects any change during capture, so a Windows refusal
    # on a critical disk is recorded rather than blocking the capture.
    param($Source, [string]$Mode)
    if ($Mode -eq 'UsedSpaceOffline') { return Protect-PrimeVhdxOfflineSource $Source }
    $refusal = $null; $map = $null
    if ($Mode -in @('UsedSpace','UsedSpaceOffline')) {
        try { Set-PrimeVhdxSourceFlags $Source -IsOffline $false -IsReadOnly $true }
        catch { if (-not (Test-PrimeVhdxCriticalDiskRefusal $_)) { throw }; $refusal = $_.Exception.Message }
        $inventory = Get-PrimeStorageInventory
        $disk = Assert-PrimeVhdxSourceIdentity $Source $inventory
        if ($null -eq $refusal -and $disk.IsReadOnly -ne $true) { throw 'Source must be read-only while refreshing the allocation map.' }
        $map = Get-PrimeVhdxSparseMap $disk $inventory
        if ($map.Sha256 -cne $Source.SparseMapSha256 -or $map.PayloadBytes -ne $Source.SparsePayloadBytes) {
            throw 'NTFS allocation changed after review. No image was written. Review a fresh plan.'
        }
    }
    if ($null -eq $refusal) {
        try { Set-PrimeVhdxSourceFlags $Source -IsOffline $true -IsReadOnly $true }
        catch { if (-not (Test-PrimeVhdxCriticalDiskRefusal $_)) { throw }; $refusal = $_.Exception.Message }
    }
    $disk = Assert-PrimeVhdxSourceIdentity $Source (Get-PrimeStorageInventory)
    return [pscustomobject][ordered]@{
        IsOffline = [bool]$disk.IsOffline; IsReadOnly = [bool]$disk.IsReadOnly
        WindowsRefusal = $refusal; SparseMap = $map
    }
}
function Write-PrimeVhdxCaptureEvent {
    param($Context, [string]$Stage, [string]$Status, $Details, [switch]$Throttled, [switch]$Required)
    if ($null -eq $Context) { return }
    $now = [DateTime]::UtcNow
    $Context.Stage = $Stage
    if ($Throttled -and $Context.LastProgress.ContainsKey($Stage) -and
            ($now - $Context.LastProgress[$Stage]).TotalSeconds -lt 15) { return }
    $Context.LastProgress[$Stage] = $now
    $stream = $null
    try {
        Assert-PrimeVhdxDestination $Context.Parameters
        [void](Assert-PrimeVhdxPath (Split-Path $Context.Path -Parent))
        if (Test-Path -LiteralPath $Context.Path) {
            $item = Get-Item -LiteralPath $Context.Path -Force
            if ($item.PSIsContainer -or ($item.Attributes -band
                    ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Compressed -bor [IO.FileAttributes]::Encrypted))) {
                throw 'Capture journal must be an ordinary file on the selected destination.'
            }
        }
        $entry = [pscustomobject][ordered]@{
            TimestampUtc=$now.ToString('o'); OperationId=$Context.OperationId
            Stage=$Stage; Status=$Status; Details=$Details
        }
        $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes((ConvertTo-Json $entry -Depth 12 -Compress)+[Environment]::NewLine)
        $fileMode = if ($Required) { [IO.FileMode]::CreateNew } else { [IO.FileMode]::Append }
        $stream = [IO.FileStream]::new($Context.Path, $fileMode, [IO.FileAccess]::Write,
            [IO.FileShare]::Read, 4096, [IO.FileOptions]::WriteThrough)
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush($true)
    } catch {
        if ($Required) { throw }
        # Losing the destination must never prevent source-state restoration.
        Write-Warning ('Could not persist VHDX capture event: '+$_.Exception.Message) -WarningAction Continue
    } finally { if ($null -ne $stream) { $stream.Dispose() } }
}

function Invoke-PrimeVhdxNativeCapture {
    param($Source, [string]$OutputPath, $SparseMap, $Protection, $RecordContext)
    # Flags must stay exactly as established by Protect-PrimeVhdxSource.
    $expectOffline = if ($null -eq $Protection) { $true } else { [bool]$Protection.IsOffline }
    $expectReadOnly = if ($null -eq $Protection) { $true } else { [bool]$Protection.IsReadOnly }
    $disk = Assert-PrimeVhdxSourceIdentity $Source (Get-PrimeStorageInventory)
    if ($disk.IsOffline -ne $expectOffline -or $disk.IsReadOnly -ne $expectReadOnly) { throw 'Source flags changed before capture.' }
    $path = '\\.\PhysicalDrive'+$disk.DiskNumber
    $job = $null; $readback = $null
    try {
        Write-PrimeVhdxCaptureEvent $RecordContext Capture Started @{FileName=$Source.FileName;SizeBytes=$Source.SizeBytes}
        # Retain each disposable object BEFORE starting native work, so Ctrl+C
        # during startup still reaches its cancellation/detach cleanup.
        if ($null -eq $SparseMap) {
            $job = [Prime.Vhdx.CloneJob]::new()
            $job.Start($path, $OutputPath, $Source.LogicalSectorSize, $Source.PhysicalSectorSize)
            while (-not $job.IsComplete) {
                $job.Refresh()
                Write-PrimeVhdxCaptureEvent $RecordContext Capture Progress @{FileName=$Source.FileName;Percent=$job.Percent} -Throttled
                Write-Progress -Id 71 -Activity ('Capturing '+$Source.FileName) -Status 'Whole-disk native clone; Ctrl+C cancels and retains staging' -PercentComplete $job.Percent
                Start-Sleep -Milliseconds 250
            }
        } else {
            $job = [Prime.Vhdx.SparseCloneJob]::new()
            $job.Start($path, $OutputPath, $Source.SizeBytes, $Source.LogicalSectorSize, $Source.PhysicalSectorSize, $SparseMap.Ranges)
            while (-not $job.IsComplete) {
                $percent = [int](100.0 * $job.WrittenBytes / $SparseMap.PayloadBytes)
                Write-PrimeVhdxCaptureEvent $RecordContext Capture Progress @{FileName=$Source.FileName;WrittenBytes=$job.WrittenBytes;PayloadBytes=$SparseMap.PayloadBytes;Percent=$percent} -Throttled
                Write-Progress -Id 71 -Activity ('Capturing '+$Source.FileName) -Status 'Used-space clone; Ctrl+C cancels and retains staging' -PercentComplete $percent
                Start-Sleep -Milliseconds 250
            }
            $job.CheckResult()
        }
        $job.Dispose(); $job = $null
        Write-PrimeVhdxCaptureEvent $RecordContext Capture Completed @{FileName=$Source.FileName}
        $disk = Assert-PrimeVhdxSourceIdentity $Source (Get-PrimeStorageInventory)
        if ($disk.IsOffline -ne $expectOffline -or $disk.IsReadOnly -ne $expectReadOnly) { throw 'Source state changed before verification.' }
        $path = '\\.\PhysicalDrive'+$disk.DiskNumber
        $readback = [Prime.Vhdx.ReadbackJob]::new()
        $method = 'FullLogicalByteComparisonAndSha256'
        Write-PrimeVhdxCaptureEvent $RecordContext Verification Started @{FileName=$Source.FileName;SizeBytes=$Source.SizeBytes}
        if ($null -eq $SparseMap) {
            $readback.Start($path, $OutputPath, [long]$Source.SizeBytes, $Source.LogicalSectorSize)
        } else {
            $method = 'PreservedBytesAndOmittedZerosComparisonAndSha256'
            $readback.StartSparse($path, $OutputPath, [long]$Source.SizeBytes, $Source.LogicalSectorSize, $SparseMap.Ranges)
        }
        while (-not $readback.IsComplete) {
            Write-PrimeVhdxCaptureEvent $RecordContext Verification Progress @{FileName=$Source.FileName;VerifiedBytes=$readback.VerifiedBytes;SizeBytes=$Source.SizeBytes} -Throttled
            Write-Progress -Id 71 -Activity ('Verifying '+$Source.FileName) -Status 'Comparing every logical byte against read-only VHDX' -PercentComplete ([int](100.0*$readback.VerifiedBytes/$Source.SizeBytes))
            Start-Sleep -Milliseconds 250
        }
        $readback.CheckResult()
        $disk = Assert-PrimeVhdxSourceIdentity $Source (Get-PrimeStorageInventory)
        if ($disk.IsOffline -ne $expectOffline -or $disk.IsReadOnly -ne $expectReadOnly) { throw 'Source flags changed during verification.' }
        $result = [pscustomobject]@{Verified=$true;VerifiedBytes=$readback.VerifiedBytes;SourceLogicalSha256=$readback.SourceSha256;ImageLogicalSha256=$readback.ImageSha256;Method=$method}
        Write-PrimeVhdxCaptureEvent $RecordContext Verification Completed $result
        $result
    } finally {
        if ($null -ne $readback) { $readback.Dispose() }
        if ($null -ne $job) { $job.Dispose() }
        Write-Progress -Id 71 -Activity 'Whole-disk VHDX capture' -Completed
    }
}
function Write-PrimeVhdxJson {
    param([string]$Path, $Data)
    [IO.File]::WriteAllText($Path, (ConvertTo-Json $Data -Depth 24)+[Environment]::NewLine, (New-Object Text.UTF8Encoding($false)))
}

function Invoke-PrimeVhdxCapture {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Plan, [Parameter(Mandatory)]$Challenge,
        [Parameter(Mandatory)][Guid]$ConfirmedPlanId, [Parameter(Mandatory)][string]$ConfirmationText,
        [Parameter(Mandatory)][switch]$CleanShutdownConfirmed,
        [Parameter(Mandatory)]$RuntimeIdentity)
    if (-not $CleanShutdownConfirmed -or -not (Test-PrimeVhdxWinPE)) { throw 'Whole-disk capture requires WinPE after an explicitly acknowledged clean server shutdown.' }
    if ($RuntimeIdentity.SchemaId -notin @('evac.runtime-build','winpe-recovery.runtime-build') -or [string]::IsNullOrWhiteSpace($RuntimeIdentity.PlatformVersion)) { throw 'A valid runtime build identity is required.' }
    if ($Plan.OperationType -ne 'CaptureWholeDisksVhdx' -or $Plan.ProviderId -ne 'microsoft.virtdisk' -or $Plan.IsMutating -ne $true) { throw 'Unsupported VHDX capture plan.' }
    [void](Test-PrimeOperationConfirmation -OperationPlan $Plan -Challenge $Challenge -ConfirmedPlanId $ConfirmedPlanId -ConfirmationText $ConfirmationText)
    $p = $Plan.Parameters
    $mode = if ($p.PSObject.Properties['Mode']) { $p.Mode } else { 'WholeDisk' }
    $fresh = New-PrimeVhdxCapturePlan -SourceDiskStableId @($p.Sources.StableId) -DestinationDiskStableId $p.DestinationDiskStableId -DestinationPartitionStableId $p.DestinationPartitionStableId -DestinationRoot $p.DestinationRoot -Name $p.Name -OperationId $Plan.OperationId -Mode $mode
    if (@($p.PSObject.Properties).Count -ne @($fresh.Parameters.PSObject.Properties).Count) { throw 'Capture plan parameters differ from the supported contract.' }
    foreach ($property in $fresh.Parameters.PSObject.Properties) {
        if ((ConvertTo-Json $property.Value -Depth 24 -Compress) -cne (ConvertTo-Json $p.($property.Name) -Depth 24 -Compress)) { throw ('Capture plan no longer matches fresh discovery: '+$property.Name) }
    }
    if ((ConvertTo-Json $fresh.PlannedMutations -Depth 8 -Compress) -cne (ConvertTo-Json $Plan.PlannedMutations -Depth 8 -Compress)) { throw 'Capture mutations differ from the supported contract.' }
    Initialize-PrimeVhdxNative
    $touched = New-Object 'System.Collections.Generic.List[object]'
    $records = New-Object 'System.Collections.Generic.List[object]'
    $restoreErrors = New-Object 'System.Collections.Generic.List[string]'
    $sparseMaps = @{}; $protection = @{}
    $failure = $null; $created = $false; $failureStage = $null
    $recordContext = [pscustomobject]@{Path=(Join-Path $p.StagingPath 'capture-events.jsonl');OperationId=$Plan.OperationId;Stage='Preparation';LastProgress=@{};Parameters=$p}
    $restoration = New-Object 'System.Collections.Generic.List[object]'
    try {
        # New GUID paths only. No overwrite, resume, or cleanup of existing captures.
        if ((Test-Path -LiteralPath $p.StagingPath) -or (Test-Path -LiteralPath $p.FinalPath)) { throw 'Capture paths appeared after confirmation; refusing overwrite.' }
        Assert-PrimeVhdxDestination $p
        [void](New-Item -ItemType Directory -Path $p.StagingPath -ErrorAction Stop)
        $created = $true
        Write-PrimeVhdxJson (Join-Path $p.StagingPath 'plan.json') $Plan
        Write-PrimeVhdxCaptureEvent $recordContext Preparation Started @{CaptureMode=$mode;RuntimeIdentity=$RuntimeIdentity;SourceCount=@($p.Sources).Count} -Required
        foreach ($source in @($p.Sources)) {
            $touched.Add($source) # Include partially completed flag changes in restoration.
            Write-PrimeVhdxCaptureEvent $recordContext SourceProtection Started @{FileName=$source.FileName}
            try { $state = Protect-PrimeVhdxSource $source $mode }
            catch {
                $prepareFailure = $_
                try {
                    $failedDisk = Assert-PrimeVhdxSourceIdentity $source (Get-PrimeStorageInventory)
                    $protection[$source.StableId] = [pscustomobject]@{IsOffline=$failedDisk.IsOffline;IsReadOnly=$failedDisk.IsReadOnly;WindowsRefusal=$prepareFailure.Exception.Message}
                } catch { }
                throw $prepareFailure
            }
            $protection[$source.StableId] = [pscustomobject][ordered]@{IsOffline=$state.IsOffline;IsReadOnly=$state.IsReadOnly;WindowsRefusal=$state.WindowsRefusal}
            Write-PrimeVhdxJson (Join-Path $p.StagingPath 'source-protection.json') $protection
            Write-PrimeVhdxCaptureEvent $recordContext SourceProtection Completed @{FileName=$source.FileName;State=$protection[$source.StableId]}
            if ($mode -in @('UsedSpace','UsedSpaceOffline')) { $sparseMaps[$source.StableId] = $state.SparseMap }
        }
        foreach ($source in @($p.Sources)) {
            # Revalidate destination path/identity before each new image, without
            # replanning sources whose volume access paths are now offline.
            Assert-PrimeVhdxDestination $p
            [void](Assert-PrimeVhdxPath $p.StagingPath)
            $output = Join-Path $p.StagingPath $source.FileName
            $verification = Invoke-PrimeVhdxNativeCapture $source $output $sparseMaps[$source.StableId] $protection[$source.StableId] -RecordContext $recordContext
            if ($verification.Verified -ne $true -or $verification.VerifiedBytes -ne $source.SizeBytes -or
                    $verification.SourceLogicalSha256 -notmatch '^[0-9a-f]{64}$' -or
                    $verification.SourceLogicalSha256 -cne $verification.ImageLogicalSha256 -or
                    ($mode -in @('UsedSpace','UsedSpaceOffline') -and $verification.Method -cne 'PreservedBytesAndOmittedZerosComparisonAndSha256')) { throw 'Full logical read-back verification did not pass.' }
            # Persist read-back independently of the potentially long file hash.
            Assert-PrimeVhdxDestination $p
            Write-PrimeVhdxJson ($output+'.verification.json') $verification
            Write-PrimeVhdxCaptureEvent $recordContext FileHash Started @{FileName=$source.FileName}
            Assert-PrimeVhdxDestination $p
            Write-Progress -Id 72 -Activity ('Hashing '+$source.FileName) -Status 'Full VHDX file SHA-256; allow another complete image read' -PercentComplete -1
            try { $fileHash=(Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash.ToLowerInvariant() }
            finally { Write-Progress -Id 72 -Activity 'Hashing VHDX file' -Completed }
            Write-PrimeVhdxCaptureEvent $recordContext FileHash Completed @{FileName=$source.FileName;Sha256=$fileHash}
            $records.Add([pscustomobject]@{Source=$source;FileName=$source.FileName;Verification=$verification;FileSha256=$fileHash;SourceProtection=$protection[$source.StableId]})
            Write-PrimeVhdxJson (Join-Path $p.StagingPath 'verified-disks.json') $records.ToArray()
        }
    } catch {
        $failure = $_; $failureStage = $recordContext.Stage
        if ($created) { Write-PrimeVhdxCaptureEvent $recordContext $failureStage Failed @{Error=$_.Exception.Message} }
    }
    finally {
        for ($i=$touched.Count-1; $i -ge 0; $i--) {
            $source = $touched[$i]
            Write-PrimeVhdxCaptureEvent $recordContext SourceRestoration Started @{FileName=$source.FileName;IsOffline=$source.OriginalIsOffline;IsReadOnly=$source.OriginalIsReadOnly}
            try {
                Set-PrimeVhdxSourceFlags $source -IsOffline $source.OriginalIsOffline -IsReadOnly $source.OriginalIsReadOnly
                $restoration.Add([pscustomobject]@{FileName=$source.FileName;Restored=$true;Error=$null})
                Write-PrimeVhdxCaptureEvent $recordContext SourceRestoration Completed $restoration[$restoration.Count-1]
            }
            catch {
                $restoreErrors.Add('Source '+$source.StableId+': '+$_.Exception.Message)
                $restoration.Add([pscustomobject]@{FileName=$source.FileName;Restored=$false;Error=$_.Exception.Message})
                Write-PrimeVhdxCaptureEvent $recordContext SourceRestoration Failed $restoration[$restoration.Count-1]
            }
        }
        if ($created) {
            try {
                Assert-PrimeVhdxDestination $p
                Write-PrimeVhdxJson (Join-Path $p.StagingPath 'source-restoration.json') $restoration.ToArray()
            } catch { Write-Warning ('Could not persist source restoration record: '+$_.Exception.Message) -WarningAction Continue }
        }
        if ($created -and ($null -ne $failure -or $restoreErrors.Count -gt 0 -or $records.Count -ne @($p.Sources).Count)) {
            Write-PrimeVhdxCaptureEvent $recordContext CaptureRun Incomplete @{FailedStage=$failureStage;VerifiedDiskCount=$records.Count;RestorationErrorCount=$restoreErrors.Count;PublicationBlocked=$true}
            Assert-PrimeVhdxDestination $p
            Write-PrimeVhdxJson (Join-Path $p.StagingPath 'failure.json') ([pscustomobject]@{
                Status='Incomplete';OperationId=$Plan.OperationId;VerifiedDiskCount=$records.Count;FailedStage=$failureStage
                Error=$(if ($null -ne $failure) {$failure.Exception.Message} else {'Capture interrupted or source flags could not be restored.'})
                SourceProtection=$protection;CaptureMode=$mode
                SourceFlagRestorationErrors=$restoreErrors.ToArray();PublicationBlocked=$true
            })
        }
    }
    if ($null -ne $failure) { throw $failure }
    if ($restoreErrors.Count -gt 0) { throw ('Source flags could not be restored; staging retained. '+($restoreErrors -join '; ')) }
    if ($records.Count -ne @($p.Sources).Count) { throw 'Incomplete capture; staging retained.' }
    Write-PrimeVhdxCaptureEvent $recordContext Publication Started @{FinalPath=$p.FinalPath}
    try {
        Assert-PrimeVhdxDestination $p
        # Publication is a same-volume directory rename after all verification and
        # source restoration, independent of the WIM image-set/restore contracts.
        $manifest = [pscustomobject][ordered]@{
            SchemaId='evac.vhdx-capture-set';SchemaVersion='1.0'
            OperationId=$Plan.OperationId;Name=$p.Name;CapturedAtUtc=[DateTime]::UtcNow.ToString('o')
            CaptureType=$(if ($mode -in @('UsedSpace','UsedSpaceOffline')) {'OfflineUsedSpaceVhdx'} else {'OfflineWholeDiskVhdx'});Status='Verified';CleanShutdownAcknowledged=$true
            SourceFlagsRestored=$true;BootTested=$false;ApplicationTested=$false
            RuntimeIdentity=$RuntimeIdentity;ProviderId='microsoft.virtdisk';Disks=$records.ToArray()
        }
        Write-PrimeVhdxJson (Join-Path $p.StagingPath 'capture-set.json') $manifest
        [IO.File]::WriteAllLines((Join-Path $p.StagingPath 'SHA256SUMS'), [string[]]@($records | ForEach-Object {$_.FileSha256+'  '+$_.FileName}), (New-Object Text.UTF8Encoding($false)))
        [IO.Directory]::Move($p.StagingPath, $p.FinalPath)
        $recordContext.Path = Join-Path $p.FinalPath 'capture-events.jsonl'
        Write-PrimeVhdxCaptureEvent $recordContext Publication Completed @{Status='Succeeded'}
    } catch {
        Write-PrimeVhdxCaptureEvent $recordContext Publication Failed @{Error=$_.Exception.Message}
        throw
    }
    [pscustomobject]@{Status='Succeeded';OperationId=$Plan.OperationId;CaptureSetPath=$p.FinalPath;DiskCount=$records.Count;BootTested=$false;ApplicationTested=$false}
}
Export-ModuleMember -Function Get-PrimeVhdxCaptureInventory, New-PrimeVhdxCapturePlan, Invoke-PrimeVhdxCapture
