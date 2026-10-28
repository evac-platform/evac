#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-MachineValue {
    param([object]$Record, [string]$Name)
    if ($null -eq $Record) { return $null }
    $property = $Record.PSObject.Properties[$Name]
    if ($null -ne $property) { return $property.Value }
    return $null
}

function Get-MachineBytes {
    param([object]$Record, [string]$Name)
    $value = Get-MachineValue $Record $Name
    [UInt64]$bytes = 0
    if ($null -eq $value -or -not [UInt64]::TryParse([string]$value, [ref]$bytes)) {
        throw "Machine assessment requires a nonnegative integer $Name."
    }
    return $bytes
}

function Add-MachineBlocker {
    param([object]$List, [string]$Code, [string]$Message, [string]$PartitionStableId)
    $List.Add([pscustomobject][ordered]@{
            Code = $Code
            PartitionStableId = $PartitionStableId
            Message = $Message
        })
}

function Get-RecoveryMachineCaptureAssessment {
    <#
    .SYNOPSIS
    Assesses one explicitly selected GPT Windows disk without changing storage.
    .DESCRIPTION
    Uses caller-supplied discovery snapshots. Enumerates every partition, rejects
    ambiguous identities and records blockers rather than silently omitting data.
    A source blueprint is not a backup, executable plan or mutation approval.
    No path is selected, mounted, read for content, unlocked or written here.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Inventory,
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$WindowsInstallations,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$SourceDiskStableId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$WindowsPartitionStableId
    )
    if ($SourceDiskStableId -match '^\s|\s$|^[A-Za-z]:?[\\/]?$' -or
            $WindowsPartitionStableId -match '^\s|\s$|^\d+$|^[A-Za-z]:?[\\/]?$') {
        throw 'Select native stable identities, not drive letters or partition numbers.'
    }
    $disks = @(Get-MachineValue $Inventory 'Disks')
    $allPartitions = @(Get-MachineValue $Inventory 'Partitions')
    $matches = @($disks | Where-Object {
            [string](Get-MachineValue $_ 'StableId') -ieq $SourceDiskStableId })
    if ($matches.Count -ne 1) { throw 'Source disk stable identity is missing or ambiguous.' }
    $disk = $matches[0]
    $diskNumber = Get-MachineValue $disk 'DiskNumber'
    [int]$nativeDiskNumber = 0
    if ($null -eq $diskNumber -or -not [int]::TryParse([string]$diskNumber, [ref]$nativeDiskNumber) -or
            $nativeDiskNumber -lt 0 -or @($disks | Where-Object {
                (Get-MachineValue $_ 'DiskNumber') -eq $diskNumber }).Count -ne 1) {
        throw 'Source disk number does not bind uniquely to the selected stable identity.'
    }
    # Numeric hardware identities are valid only when discovery binds them
    # uniquely. Disk numbers are never accepted as substitutes for StableId.
    $windows = @($allPartitions | Where-Object {
            [string](Get-MachineValue $_ 'StableId') -ieq $WindowsPartitionStableId })
    if ($windows.Count -ne 1 -or (Get-MachineValue $windows[0] 'DiskNumber') -ne $diskNumber) {
        throw 'The selected Windows partition must bind uniquely to the selected source disk.'
    }
    $partitions = @($allPartitions | Where-Object {
            (Get-MachineValue $_ 'DiskNumber') -eq $diskNumber } |
        Sort-Object { Get-MachineBytes $_ 'OffsetBytes' })
    $blockers = New-Object 'System.Collections.Generic.List[object]'
    foreach ($flag in @('IsBoot', 'IsSystem', 'IsOffline')) {
        $value = Get-MachineValue $disk $flag
        if ($value -isnot [bool] -or $value) {
            Add-MachineBlocker $blockers 'SourceDiskUnsafe' "Source disk $flag is set or unknown." ''
        }
    }
    if ([string](Get-MachineValue $disk 'PartitionStyle') -ne 'GPT') {
        Add-MachineBlocker $blockers 'UnsupportedPartitionStyle' 'Initial machine recovery supports GPT/UEFI sources only.' ''
    }
    if ([string](Get-MachineValue $disk 'BusType') -notin @('USB','SATA','ATA','NVMe','SAS','SCSI','RAID','SD','MMC','1394','File Backed Virtual')) {
        Add-MachineBlocker $blockers 'UnsupportedBackingStorage' 'Unknown or pooled backing storage needs a separate capture contract.' ''
    }
    if (@(Get-MachineValue $disk 'ProtectedReasons') -contains 'TechnicianDefined') {
        Add-MachineBlocker $blockers 'TechnicianProtected' 'The selected disk is explicitly protected.' ''
    }
    [UInt64]$diskBytes = Get-MachineBytes $disk 'SizeBytes'
    [UInt32]$logicalBytes = 0
    [UInt32]$physicalBytes = 0
    $logical = if ([UInt32]::TryParse([string](Get-MachineValue $disk 'LogicalSectorSize'), [ref]$logicalBytes)) { $logicalBytes } else { $null }
    $physical = if ([UInt32]::TryParse([string](Get-MachineValue $disk 'PhysicalSectorSize'), [ref]$physicalBytes)) { $physicalBytes } else { $null }
    $geometryKnown = [string]$logical -in @('512','4096') -and
        [string]$physical -in @('512','4096') -and [decimal]$physical -ge [decimal]$logical
    if (-not $geometryKnown) {
        Add-MachineBlocker $blockers 'SectorGeometryUnknown' 'Known supported logical and physical sector sizes are required.' ''
    }
    $installations = @($WindowsInstallations | Where-Object {
            [string](Get-MachineValue $_ 'PartitionStableId') -ieq $WindowsPartitionStableId -and
            [string](Get-MachineValue $_ 'DiskStableId') -ieq $SourceDiskStableId })
    $installation = $null
    if ($installations.Count -eq 1) { $installation = $installations[0] }
    if ($null -eq $installation -or
            (Get-MachineValue $installation 'IsAccessible') -isnot [bool] -or
            (Get-MachineValue $installation 'IsAccessible') -ne $true -or
            [string](Get-MachineValue $installation 'WindowsPresence') -ne 'Confirmed' -or
            (Get-MachineValue $installation 'HasSoftwareHive') -ne $true) {
        Add-MachineBlocker $blockers 'WindowsNotConfirmed' 'One accessible offline Windows installation with both hives must match the explicit identities.' $WindowsPartitionStableId
    }

    $records = New-Object 'System.Collections.Generic.List[object]'
    [decimal]$previousEnd = 0
    [decimal]$estimate = 0
    foreach ($partition in $partitions) {
        $id = [string](Get-MachineValue $partition 'StableId')
        $number = Get-MachineValue $partition 'PartitionNumber'
        $native = Get-MachineValue $partition 'IdentityIsNative'
        [Guid]$partitionGuid = [Guid]::Empty
        if ([string]::IsNullOrWhiteSpace($id) -or $id -match '^\d+$|^[A-Za-z]:?[\\/]?$' -or
                -not [Guid]::TryParse($id, [ref]$partitionGuid) -or $partitionGuid -eq [Guid]::Empty -or
                $native -ne $true -or @($allPartitions | Where-Object {
                    [string](Get-MachineValue $_ 'StableId') -ieq $id }).Count -ne 1 -or
                $null -eq $number -or @($partitions | Where-Object {
                    (Get-MachineValue $_ 'PartitionNumber') -eq $number }).Count -ne 1) {
            Add-MachineBlocker $blockers 'PartitionIdentityInvalid' 'Each partition needs a unique native identity and partition-number binding.' $id
        }
        [UInt64]$offset = Get-MachineBytes $partition 'OffsetBytes'
        [UInt64]$size = Get-MachineBytes $partition 'SizeBytes'
        [decimal]$end = [decimal]$offset + [decimal]$size
        if ($size -eq 0 -or $offset -lt $previousEnd -or $end -gt $diskBytes -or
                ($geometryKnown -and ($offset -lt (34 * [decimal]$logical) -or
                    $end -gt ([decimal]$diskBytes - 33 * [decimal]$logical) -or
                    $offset % [UInt64]$logical -ne 0 -or $size % [UInt64]$logical -ne 0))) {
            Add-MachineBlocker $blockers 'PartitionGeometryInvalid' 'Partition bounds overlap, exceed the disk/GPT area, are empty or are not sector-aligned.' $id
        }
        $previousEnd = [Math]::Max($previousEnd, $end)
        $gptType = ([string](Get-MachineValue $partition 'GptType')).Trim('{}').ToLowerInvariant()
        $role = switch ($gptType) {
            'c12a7328-f81f-11d2-ba4b-00a0c93ec93b' { 'EFI' }
            'e3c9e316-0b5c-4db8-817d-f92df00215ae' { 'MSR' }
            'de94bba4-06d1-4d40-a16a-bfd50179d6ac' { 'WinRE' }
            'ebd0a0a2-b9e5-4433-87c0-68b6b72699c7' {
                if ($id -ieq $WindowsPartitionStableId) { 'Windows' } else { 'Data' }
            }
            default { 'Other' }
        }
        $filesystem = [string](Get-MachineValue $partition 'FileSystem')
        $action = if ($role -eq 'MSR') { 'RecreateReservedPartition' }
            elseif ($role -in @('EFI','Windows','WinRE')) { 'CapturePartitionContents' }
            else { 'Unsupported' }
        if ($action -eq 'Unsupported') {
            Add-MachineBlocker $blockers 'UnsupportedPartition' 'Additional data, OEM or unknown partitions must not be omitted from a machine backup.' $id
        }
        if (($role -eq 'EFI' -and $filesystem -ne 'FAT32') -or
                ($role -in @('Windows','WinRE') -and $filesystem -ne 'NTFS') -or
                ($role -eq 'MSR' -and -not [string]::IsNullOrWhiteSpace($filesystem))) {
            Add-MachineBlocker $blockers 'UnsupportedFilesystem' 'The partition filesystem does not match its machine-recovery role.' $id
        }
        foreach ($flag in @('IsBoot','IsSystem','IsOffline')) {
            $value = Get-MachineValue $partition $flag
            if ($value -isnot [bool] -or $value) {
                Add-MachineBlocker $blockers 'SourcePartitionUnsafe' "Source partition $flag is set or unknown." $id
            }
        }
        if (@(Get-MachineValue $partition 'ProtectedReasons') -contains 'TechnicianDefined') {
            Add-MachineBlocker $blockers 'TechnicianProtected' 'The selected partition is explicitly protected.' $id
        }
        $paths = @(@(Get-MachineValue $partition 'AccessPaths') | Where-Object {
                -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { [string]$_ })
        $encryption = Get-MachineValue $partition 'BitLockerAssessment'
        $encryptionState = [string](Get-MachineValue $encryption 'Status')
        $required = [UInt64]0
        $basis = 'NoContent'
        if ($action -eq 'CapturePartitionContents') {
            if ($paths.Count -eq 0) {
                Add-MachineBlocker $blockers 'ContentNotAccessible' 'No discovered access path is available; assessment never mounts or assigns letters.' $id
            }
            if ($encryptionState -ne 'NotEncrypted') {
                Add-MachineBlocker $blockers 'EncryptionNotSupported' 'Encrypted or unknown encryption state requires a separate preservation policy.' $id
            }
            $remaining = Get-MachineValue $partition 'SizeRemainingBytes'
            [UInt64]$remainingBytes = 0
            $basis = 'PartitionCapacityFallback'
            [decimal]$occupied = $size
            if ($null -ne $remaining -and [UInt64]::TryParse([string]$remaining, [ref]$remainingBytes) -and $remainingBytes -le $size) {
                $occupied = [decimal]$size - $remainingBytes
                $basis = 'OccupiedBytesWithMargin'
            }
            [decimal]$bytes = $occupied + [Math]::Max([decimal]268435456, [Math]::Ceiling($occupied / 10))
            if ($bytes -gt [UInt64]::MaxValue) { throw 'Machine capture estimate overflow.' }
            $required = [UInt64]$bytes
            $estimate += $bytes
        }
        $records.Add([pscustomobject][ordered]@{
                Order = $records.Count + 1
                PartitionStableId = $id
                Role = $role
                GptType = $gptType
                OffsetBytes = $offset
                SizeBytes = $size
                FileSystem = $filesystem
                IsHidden = Get-MachineValue $partition 'IsHidden'
                NoDefaultDriveLetter = Get-MachineValue $partition 'NoDefaultDriveLetter'
                IsReadOnly = Get-MachineValue $partition 'IsReadOnly'
                AccessPaths = $paths
                EncryptionState = $encryptionState
                ContentAction = $action
                EstimatedCaptureBytes = $required
                EstimateBasis = $basis
            })
    }
    foreach ($role in @('EFI','MSR','Windows','WinRE')) {
        $count = @($records | Where-Object Role -eq $role).Count
        if (($role -ne 'WinRE' -and $count -ne 1) -or ($role -eq 'WinRE' -and $count -gt 1)) {
            Add-MachineBlocker $blockers 'UnsupportedRoleCount' "Expected one EFI, MSR and Windows partition, and at most one WinRE; found $count $role." ''
        }
    }
    if ($null -ne $installation) {
        $root = [string](Get-MachineValue $installation 'RootPath')
        $windowsRecord = @($records | Where-Object Role -eq 'Windows')
        if ($windowsRecord.Count -ne 1 -or [string]::IsNullOrWhiteSpace($root) -or
                @($windowsRecord[0].AccessPaths | Where-Object {
                    $_.TrimEnd('\','/') -ieq $root.TrimEnd('\','/') }).Count -eq 0) {
            Add-MachineBlocker $blockers 'WindowsPathBindingInvalid' 'Windows discovery root must match an access path of the selected partition.' $WindowsPartitionStableId
        }
    }
    if ($estimate -gt [UInt64]::MaxValue) { throw 'Machine capture estimate overflow.' }
    return [pscustomobject][ordered]@{
        SchemaId = 'winpe-recovery.machine-capture-assessment'
        SchemaVersion = '1.0'
        SourceDiskStableId = [string](Get-MachineValue $disk 'StableId')
        WindowsPartitionStableId = $WindowsPartitionStableId
        PartitionStyle = [string](Get-MachineValue $disk 'PartitionStyle')
        DiskSizeBytes = $diskBytes
        LogicalSectorSize = $logical
        PhysicalSectorSize = $physical
        SourceLayoutSupported = ($blockers.Count -eq 0)
        AuthorizesMutation = $false
        ExecutionSupported = $false
        ReadyForCapture = $false
        BootQualified = $false
        EstimatedCaptureBytes = [UInt64]$estimate
        Partitions = $records.ToArray()
        Blockers = $blockers.ToArray()
        RequiredNextSteps = @(
            'Bind an explicitly selected repository on a different disk and validate aggregate capacity.'
            'Read and bind complete native GPT metadata and attributes; validate snapshot freshness before writes.'
            'Qualify a content provider for every required partition, including EFI and WinRE.'
            'Capture all required content into one operation-owned RecoverySnapshot staging set.'
            'Verify every payload and layout binding before evidence and atomic publication.'
            'Implement confirmed reconstruction, content restore, boot provisioning and WinRE registration.'
            'Qualify genuine restored Windows boot and Windows recovery availability.'
        )
    }
}

Export-ModuleMember -Function Get-RecoveryMachineCaptureAssessment
