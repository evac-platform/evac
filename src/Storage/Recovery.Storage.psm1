#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$timeModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Core/Time/Recovery.Time.psd1'
Import-Module $timeModule -ErrorAction Stop


function Get-RecoveryStorageProperty {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$InputObject,

        [Parameter(Mandatory)]
        [string]$Name
    )

    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) {
        return $null
    }

    return $property.Value
}


function ConvertTo-RecoveryStringArray {
    [CmdletBinding()]
    param (
        [AllowNull()]
        [object]$Value
    )

    if ($null -eq $Value) {
        return @()
    }

    return @($Value | ForEach-Object { [string]$_ })
}


function Test-RecoveryStorageCommand {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Name
    )

    return $null -ne (Get-Command -Name $Name -ErrorAction SilentlyContinue)
}


function Invoke-RecoveryDiskQuery {
    [CmdletBinding()]
    param()

    $command = Get-Command -Name 'Get-Disk' -ErrorAction SilentlyContinue
    if ($null -eq $command) {
        return
    }

    & $command -ErrorAction Stop
}


function Invoke-RecoveryPartitionQuery {
    [CmdletBinding()]
    param (
        [int]$DiskNumber,

        [switch]$FilterByDisk
    )

    $command = Get-Command -Name 'Get-Partition' -ErrorAction SilentlyContinue
    if ($null -eq $command) {
        return
    }

    if ($FilterByDisk) {
        & $command -DiskNumber $DiskNumber -ErrorAction Stop
    }
    else {
        & $command -ErrorAction Stop
    }
}


function Test-RecoveryStorageIdentityValue {
    [CmdletBinding()]
    param (
        [AllowNull()][object]$Value,
        [AllowNull()][object]$BusType
    )

    $text = [string]$Value
    if ([string]::IsNullOrWhiteSpace($text)) { return $false }
    $text = $text.Trim()
    $generic = @('Unknown', 'Unspecified', 'USB', 'SATA', 'ATA', 'NVMe',
        'SAS', 'SCSI', 'RAID', 'SD', 'MMC', '1394')
    return $text -notin $generic -and
        -not $text.Equals([string]$BusType, [StringComparison]::OrdinalIgnoreCase)
}


function Test-RecoveryHealthyOperationalStatus {
    [CmdletBinding()]
    param ([AllowNull()][object]$Value)

    $statuses = @(ConvertTo-RecoveryStringArray $Value)
    if ($statuses.Count -eq 0) { return $false }
    return @($statuses | Where-Object { $_ -notin @('OK', 'Online') }).Count -eq 0
}

function Get-RecoveryPartitionRole {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$Partition)

    $gptType = ([string](Get-RecoveryStorageProperty $Partition 'GptType')).
        Trim().Trim('{', '}').ToLowerInvariant()
    switch ($gptType) {
        'c12a7328-f81f-11d2-ba4b-00a0c93ec93b' { return 'EfiSystem' }
        'e3c9e316-0b5c-4db8-817d-f92df00215ae' { return 'MicrosoftReserved' }
        'de94bba4-06d1-4d40-a16a-bfd50179d6ac' { return 'WindowsRecovery' }
        'ebd0a0a2-b9e5-4433-87c0-68b6b72699c7' { return 'BasicData' }
    }
    $type = [string](Get-RecoveryStorageProperty $Partition 'Type')
    $mbrType = [string](Get-RecoveryStorageProperty $Partition 'MbrType')
    if ($type -match '(?i)recovery' -or $mbrType -match '^(0x)?27$') {
        return 'WindowsRecovery'
    }
    if ($type -match '(?i)efi|system' -or $mbrType -match '^(0x)?ef$') {
        return 'EfiSystem'
    }
    if ($type -match '(?i)microsoft reserved|\bmsr\b') {
        return 'MicrosoftReserved'
    }
    if ($type -match '(?i)oem|reserved' -or
            $mbrType -match '^(0x)?(12|de|84|ee)$') {
        return 'OemOrReserved'
    }
    return 'DataOrUnknown'
}

function New-RecoveryDerivedMbrPartitionIdentity {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ParentDiskStableId,
        [Parameter(Mandatory)][object]$Partition
    )

    $material = @(
        'mbr-partition-v1'
        $ParentDiskStableId.Trim()
        [string](Get-RecoveryStorageProperty $Partition 'PartitionNumber')
        [string](Get-RecoveryStorageProperty $Partition 'OffsetBytes')
        [string](Get-RecoveryStorageProperty $Partition 'SizeBytes')
        [string](Get-RecoveryStorageProperty $Partition 'MbrType')
    ) -join '|'
    $algorithm = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes($material)
        $hash = $algorithm.ComputeHash($bytes)
        return 'derived:mbr:sha256:{0}' -f (($hash | ForEach-Object {
                    $_.ToString('x2')
                }) -join '')
    }
    finally { $algorithm.Dispose() }
}

function Invoke-RecoveryVolumeQuery {
    <#
    .SYNOPSIS
    Returns the volume for one partition.

    .DESCRIPTION
    Get-Volume -Partition costs a full association query per partition (about
    170 ms each in WinPE), so a caller enumerating many partitions passes one
    shared -Lookup table. The first call fills it from a single Get-Volume; later
    calls match each partition's volume-GUID access path against it. Anything
    that cannot be matched unambiguously falls back to the original
    per-partition query, so results are unchanged.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$Partition,
        [hashtable]$Lookup
    )

    $command = Get-Command -Name 'Get-Volume' -ErrorAction SilentlyContinue
    if ($null -eq $command) { return }
    if ($null -ne $Lookup) {
        if (-not $Lookup.ContainsKey('Volumes')) {
            $Lookup['Volumes'] = $null
            try {
                $index = @{}
                foreach ($candidate in @(& $command -ErrorAction Stop)) {
                    $key = ([string](Get-RecoveryStorageProperty `
                            -InputObject $candidate -Name 'UniqueId')).Trim().ToLowerInvariant()
                    if (-not [string]::IsNullOrWhiteSpace($key)) {
                        $index[$key] = $candidate
                    }
                }
                $Lookup['Volumes'] = $index
            }
            catch { $Lookup['Volumes'] = $null }
        }
        $index = $Lookup['Volumes']
        # A partition that reports an AccessPaths property (even an empty one)
        # is authoritative: no volume-GUID path means no volume to look up.
        $hasAccessPaths = $null -ne $Partition.PSObject.Properties['AccessPaths']
        $accessPaths = Get-RecoveryStorageProperty `
            -InputObject $Partition -Name 'AccessPaths'
        if ($null -ne $index -and $hasAccessPaths) {
            $guidPaths = @(ConvertTo-RecoveryStringArray $accessPaths |
                ForEach-Object { ([string]$_).Trim().ToLowerInvariant() } |
                Where-Object { $_ -like '\\?\volume{*' })
            if ($guidPaths.Count -eq 0) { return }
            $hits = @($guidPaths | Where-Object { $index.ContainsKey($_) } |
                Select-Object -Unique)
            if ($hits.Count -eq 1) { return $index[$hits[0]] }
        }
    }
    try {
        & $command -Partition $Partition -ErrorAction Stop
    }
    catch {
        Write-Verbose "No volume metadata is available for the discovered partition."
    }
}


function Invoke-RecoveryBitLockerQuery {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][string]$MountPoint)

    $bitLockerCommand = Get-Command -Name 'Get-BitLockerVolume' `
        -ErrorAction SilentlyContinue
    if ($null -ne $bitLockerCommand) {
        $volume = Get-BitLockerVolume -MountPoint $MountPoint -ErrorAction Stop
        if ($null -eq $volume) { return $null }
        return [pscustomobject][ordered]@{
            Provider = 'Get-BitLockerVolume'
            VolumeStatus = [string](Get-RecoveryStorageProperty $volume 'VolumeStatus')
            LockStatus = [string](Get-RecoveryStorageProperty $volume 'LockStatus')
            ProtectionStatus = [string](Get-RecoveryStorageProperty $volume 'ProtectionStatus')
            EncryptionPercentage = Get-RecoveryStorageProperty $volume 'EncryptionPercentage'
        }
    }

    $getCim = Get-Command -Name 'Get-CimInstance' -ErrorAction SilentlyContinue
    $invokeCim = Get-Command -Name 'Invoke-CimMethod' -ErrorAction SilentlyContinue
    if ($null -eq $getCim -or $null -eq $invokeCim) { return $null }
    $drive = [IO.Path]::GetPathRoot($MountPoint).TrimEnd('\')
    $filter = if ($MountPoint -match '^\\\\\?\\Volume\{[0-9a-fA-F-]{36}\}\\$') {
        # Hidden recovery/data volumes can have a volume GUID without a letter.
        "DeviceID = '"+$MountPoint.Replace('\','\\').Replace("'","''")+"'"
    } elseif ($MountPoint -match '^[A-Za-z]:[\\/]?$' -and $drive -match '^[A-Za-z]:$') {
        "DriveLetter = '"+$drive.Replace("'", "''")+"'"
    } else { return $null }
    $volume = Get-CimInstance `
        -Namespace 'root\cimv2\Security\MicrosoftVolumeEncryption' `
        -ClassName 'Win32_EncryptableVolume' `
        -Filter $filter `
        -ErrorAction Stop
    if ($null -eq $volume) { return $null }
    $conversion = Invoke-CimMethod -InputObject $volume `
        -MethodName GetConversionStatus -ErrorAction Stop
    $lock = Invoke-CimMethod -InputObject $volume `
        -MethodName GetLockStatus -ErrorAction Stop
    $protection = Invoke-CimMethod -InputObject $volume `
        -MethodName GetProtectionStatus -ErrorAction Stop
    foreach ($result in @($conversion,$lock,$protection)) {
        $returnValue = Get-RecoveryStorageProperty $result 'ReturnValue'
        if ($null -eq $returnValue -or [UInt32]$returnValue -ne 0) { throw 'BitLocker provider did not return a successful assessment.' }
    }
    if ($null -eq (Get-RecoveryStorageProperty $conversion 'ConversionStatus') -or
            $null -eq (Get-RecoveryStorageProperty $lock 'LockStatus') -or
            $null -eq (Get-RecoveryStorageProperty $protection 'ProtectionStatus')) {
        throw 'BitLocker provider returned an incomplete assessment.'
    }
    return [pscustomobject][ordered]@{
        Provider = 'Win32_EncryptableVolume'
        VolumeStatus = [int](Get-RecoveryStorageProperty $conversion 'ConversionStatus')
        LockStatus = [int](Get-RecoveryStorageProperty $lock 'LockStatus')
        ProtectionStatus = [int](Get-RecoveryStorageProperty $protection 'ProtectionStatus')
        EncryptionPercentage = Get-RecoveryStorageProperty $conversion 'EncryptionPercentage'
    }
}


function Get-RecoveryBitLockerAssessment {
    <#
    .SYNOPSIS
    Assesses BitLocker state without unlocking or changing the volume.
    #>
    [CmdletBinding()]
    param ([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$MountPoint)

    try {
        $raw = Invoke-RecoveryBitLockerQuery -MountPoint $MountPoint
        if ($null -eq $raw) {
            return [pscustomobject][ordered]@{
                Status = 'Unsupported'; Provider = $null
                VolumeStatus = $null; LockStatus = $null
                ProtectionStatus = $null; EncryptionPercentage = $null
                Detail = 'No supported read-only BitLocker provider is available.'
                Error = $null
            }
        }
        $volumeStatus = Get-RecoveryStorageProperty $raw 'VolumeStatus'
        $lockStatus = Get-RecoveryStorageProperty $raw 'LockStatus'
        $protectionStatus = Get-RecoveryStorageProperty $raw 'ProtectionStatus'
        $isDecrypted = [string]$volumeStatus -in @('FullyDecrypted', '0')
        $isLocked = [string]$lockStatus -in @('Locked', '1')
        $protectionOff = [string]$protectionStatus -in @('Off', '0')
        $status = if ($isDecrypted) { 'NotEncrypted' }
            elseif ($isLocked) { 'EncryptedLocked' }
            elseif ($protectionOff) { 'ProtectionSuspended' }
            elseif ([string]$lockStatus -in @('Unlocked', '0')) {
                'EncryptedUnlocked'
            }
            else { 'Unknown' }
        return [pscustomobject][ordered]@{
            Status = $status
            Provider = Get-RecoveryStorageProperty $raw 'Provider'
            VolumeStatus = $volumeStatus
            LockStatus = $lockStatus
            ProtectionStatus = $protectionStatus
            EncryptionPercentage = Get-RecoveryStorageProperty $raw 'EncryptionPercentage'
            Detail = "BitLocker assessment completed with status '$status'."
            Error = $null
        }
    }
    catch {
        return [pscustomobject][ordered]@{
            Status = 'AssessmentFailed'; Provider = $null
            VolumeStatus = $null; LockStatus = $null
            ProtectionStatus = $null; EncryptionPercentage = $null
            Detail = 'Read-only BitLocker assessment failed.'
            Error = [pscustomobject][ordered]@{
                Type = $_.Exception.GetType().FullName
                Message = $_.Exception.Message
                FullyQualifiedErrorId = $_.FullyQualifiedErrorId
                ScriptStackTrace = $_.ScriptStackTrace
            }
        }
    }
}


function Get-RecoveryDisk {
    <#
    .SYNOPSIS
    Enumerates disks without selecting or modifying any disk.

    .DESCRIPTION
    Normalizes data returned by the Windows Storage module. Disk numbers are
    included for display only; StableId is never synthesized from enumeration
    order. No storage mutation commands are called.
    #>
    [CmdletBinding()]
    param()

    $records = New-Object System.Collections.Generic.List[object]
    $sourceDisks = @(Invoke-RecoveryDiskQuery)
    foreach ($disk in $sourceDisks) {
        $uniqueId = Get-RecoveryStorageProperty -InputObject $disk -Name 'UniqueId'
        $guid = Get-RecoveryStorageProperty -InputObject $disk -Name 'Guid'
        $serialNumber = Get-RecoveryStorageProperty `
            -InputObject $disk `
            -Name 'SerialNumber'

        $stableId = $null
        $identityKind = $null
        $busType = Get-RecoveryStorageProperty -InputObject $disk -Name 'BusType'
        foreach ($candidate in @(
                @{ Kind = 'UniqueId'; Value = $(if (Test-RecoveryStorageIdentityValue $uniqueId $busType) { $uniqueId } else { $null }) }
                @{ Kind = 'Guid'; Value = $guid }
                @{ Kind = 'SerialNumber'; Value = $serialNumber }
            )) {
            if (-not [string]::IsNullOrWhiteSpace([string]$candidate.Value)) {
                $stableId = ([string]$candidate.Value).Trim()
                $identityKind = $candidate.Kind
                break
            }
        }

        $size = Get-RecoveryStorageProperty -InputObject $disk -Name 'Size'
        if ($null -ne $size) {
            $size = [UInt64]$size
        }

        $operationalStatus = @(ConvertTo-RecoveryStringArray `
            (Get-RecoveryStorageProperty -InputObject $disk -Name 'OperationalStatus'))
        $healthStatus = Get-RecoveryStorageProperty -InputObject $disk -Name 'HealthStatus'
        $isOffline = Get-RecoveryStorageProperty -InputObject $disk -Name 'IsOffline'
        $isReadOnly = Get-RecoveryStorageProperty -InputObject $disk -Name 'IsReadOnly'
        $externalBus = [string]$busType -in @('USB', 'SD', 'MMC', '1394')
        $flags = New-Object System.Collections.Generic.List[string]
        $protectedReasons = New-Object System.Collections.Generic.List[string]
        if ([string]::IsNullOrWhiteSpace([string]$stableId)) { $flags.Add('MissingStableIdentity') }
        if ($null -eq $size -or $size -eq 0) { $flags.Add('ZeroSize') }
        if ($isOffline -eq $true) { $flags.Add('Offline') }
        if ($isReadOnly -eq $true) { $flags.Add('ReadOnly') }
        if ((Get-RecoveryStorageProperty -InputObject $disk -Name 'IsBoot') -eq $true) { $flags.Add('BootDisk') }
        if ((Get-RecoveryStorageProperty -InputObject $disk -Name 'IsSystem') -eq $true) { $flags.Add('SystemDisk') }
        if (@($operationalStatus | Where-Object { $_ -eq 'No Media' }).Count -gt 0) { $flags.Add('NoMedia') }
        if ([string]::IsNullOrWhiteSpace([string]$healthStatus)) {
            $flags.Add('DiskHealthUnknown')
        }
        elseif ([string]$healthStatus -ne 'Healthy') { $flags.Add('DiskHealthNotHealthy') }
        if ($operationalStatus.Count -eq 0) {
            $flags.Add('DiskOperationalStatusUnknown')
        }
        elseif (-not (Test-RecoveryHealthyOperationalStatus $operationalStatus) -and
                'NoMedia' -notin $flags) { $flags.Add('DiskOperationalStatusNotHealthy') }
        if ($null -ne $busType -and -not $externalBus) {
            $protectedReasons.Add('InternalDisk')
        }
        if ((Get-RecoveryStorageProperty -InputObject $disk -Name 'IsBoot') -eq $true -or
                (Get-RecoveryStorageProperty -InputObject $disk -Name 'IsSystem') -eq $true) {
            $protectedReasons.Add('BootCritical')
        }
        if ((Get-RecoveryStorageProperty -InputObject $disk -Name 'TechnicianProtected') -eq $true) {
            $protectedReasons.Add('TechnicianDefined')
        }
        $addressable = -not [string]::IsNullOrWhiteSpace([string]$stableId) -and
            $null -ne $size -and $size -gt 0 -and $isOffline -ne $true -and
            $isReadOnly -ne $true -and 'NoMedia' -notin $flags

        $records.Add([pscustomobject]@{
            StableId         = $stableId
            IdentityKind     = $identityKind
            DiskNumber       = Get-RecoveryStorageProperty -InputObject $disk -Name 'Number'
            UniqueId         = $uniqueId
            Guid             = $guid
            SerialNumber     = $serialNumber
            FriendlyName     = Get-RecoveryStorageProperty -InputObject $disk -Name 'FriendlyName'
            Manufacturer     = Get-RecoveryStorageProperty -InputObject $disk -Name 'Manufacturer'
            Model            = Get-RecoveryStorageProperty -InputObject $disk -Name 'Model'
            SizeBytes        = $size
            LogicalSectorSize = Get-RecoveryStorageProperty -InputObject $disk -Name 'LogicalSectorSize'
            PhysicalSectorSize = Get-RecoveryStorageProperty -InputObject $disk -Name 'PhysicalSectorSize'
            PartitionStyle   = Get-RecoveryStorageProperty -InputObject $disk -Name 'PartitionStyle'
            BusType          = $busType
            OperationalStatus = $operationalStatus
            HealthStatus     = $healthStatus
            IsBoot           = Get-RecoveryStorageProperty -InputObject $disk -Name 'IsBoot'
            IsSystem         = Get-RecoveryStorageProperty -InputObject $disk -Name 'IsSystem'
            IsOffline        = $isOffline
            IsReadOnly       = $isReadOnly
            IsInternal       = if ($null -eq $busType) { $null } else { -not $externalBus }
            IsExternal       = if ($null -eq $busType) { $null } else { $externalBus }
            IsRemovable      = if ($null -eq $busType) { $null } else { $externalBus }
            SafetyFlags      = $flags.ToArray()
            AddressableForMutation = $addressable
            ProtectedReasons = $protectedReasons.ToArray()
            IsEligibleForGuardedMutation = $addressable -and
                $flags.Count -eq 0 -and $protectedReasons.Count -eq 0
            Location         = Get-RecoveryStorageProperty -InputObject $disk -Name 'Location'
            DevicePath       = Get-RecoveryStorageProperty -InputObject $disk -Name 'Path'
        })
    }

    $ambiguous = @($records | Where-Object {
            -not [string]::IsNullOrWhiteSpace([string]$_.StableId)
        } | Group-Object StableId | Where-Object Count -gt 1)
    foreach ($record in $records) {
        if (@($ambiguous | Where-Object Name -eq $record.StableId).Count -gt 0) {
            $record.SafetyFlags = @($record.SafetyFlags) + 'AmbiguousStableIdentity'
            $record.AddressableForMutation = $false
            $record.IsEligibleForGuardedMutation = $false
        }
        $record
    }
}



function Invoke-RecoveryVolumeReadOnlyQuery {
    <# Read-only native fallback for mounted volumes whose partition provider
       omits IsReadOnly (observed for FAT32 EFI in WinPE). Failure stays unknown.
       https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-getvolumeinformationw #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$VolumePath)
    if ($VolumePath -notmatch '^\\\\\?\\Volume\{[0-9a-fA-F-]{36}\}\\$') { return $null }
    try {
        if ($null -eq ('RecoveryPlatform.NativeVolumeFlags' -as [type])) {
            Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
namespace RecoveryPlatform {
    public static class NativeVolumeFlags {
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool GetVolumeInformationW(string root,
            IntPtr volumeName, uint volumeNameSize, out uint serial,
            out uint maximumComponent, out uint flags,
            IntPtr fileSystemName, uint fileSystemNameSize);
    }
}
"@ -ErrorAction Stop
        }
        [uint32]$serial=0;[uint32]$maximum=0;[uint32]$flags=0
        $ok=[RecoveryPlatform.NativeVolumeFlags]::GetVolumeInformationW(
            $VolumePath,[IntPtr]::Zero,0,[ref]$serial,[ref]$maximum,[ref]$flags,[IntPtr]::Zero,0)
        if ($ok) { return [bool](($flags -band 0x00080000) -ne 0) }
    } catch { return $null }
    return $null
}

function Get-RecoveryPartition {
    <#
    .SYNOPSIS
    Enumerates partitions without selecting or modifying them.

    .PARAMETER DiskNumber
    Optionally limits discovery to an explicitly supplied disk number. Omitting
    this parameter enumerates all partitions; no default disk is inferred.
    #>
    [CmdletBinding()]
    param (
        [ValidateRange(0, [int]::MaxValue)]
        [int]$DiskNumber
    )

    if ($PSBoundParameters.ContainsKey('DiskNumber')) {
        $sourcePartitions = @(
            Invoke-RecoveryPartitionQuery `
                -DiskNumber $DiskNumber `
                -FilterByDisk
        )
    }
    else {
        $sourcePartitions = @(Invoke-RecoveryPartitionQuery)
    }

    $volumeLookup = @{}
    foreach ($partition in $sourcePartitions) {
        $volume = @(Invoke-RecoveryVolumeQuery -Partition $partition -Lookup $volumeLookup)
        $volumeRecord = if ($volume.Count -eq 1) { $volume[0] } else { $null }
        $size = Get-RecoveryStorageProperty -InputObject $partition -Name 'Size'
        if ($null -ne $size) {
            $size = [UInt64]$size
        }

        $offset = Get-RecoveryStorageProperty -InputObject $partition -Name 'Offset'
        if ($null -ne $offset) {
            $offset = [UInt64]$offset
        }

        $driveLetter = Get-RecoveryStorageProperty `
            -InputObject $partition `
            -Name 'DriveLetter'
        if ([string]::IsNullOrWhiteSpace([string]$driveLetter)) {
            $driveLetter = $null
        }
        else {
            $driveLetter = [string]$driveLetter
        }

        $partitionGuid = Get-RecoveryStorageProperty `
            -InputObject $partition `
            -Name 'Guid'
        $role = Get-RecoveryPartitionRole -Partition $partition
        $readOnly = Get-RecoveryStorageProperty -InputObject $partition -Name 'IsReadOnly'
        $readOnlySource = if ($readOnly -is [bool]) { 'NativePartition' } else { 'Unknown' }
        if ($readOnly -isnot [bool] -and $null -ne $volumeRecord) {
            $nativeVolumePath = Get-RecoveryStorageProperty -InputObject $volumeRecord -Name 'Path'
            if (-not [string]::IsNullOrWhiteSpace([string]$nativeVolumePath)) {
                $readOnly = Invoke-RecoveryVolumeReadOnlyQuery -VolumePath $nativeVolumePath
                if ($readOnly -is [bool]) { $readOnlySource = 'NativeVolumeFlags' }
            }
        }

        [pscustomobject]@{
            StableId        = if ($partitionGuid) { [string]$partitionGuid } else { $null }
            IdentityIsNative = [bool]$partitionGuid
            DiskNumber      = Get-RecoveryStorageProperty -InputObject $partition -Name 'DiskNumber'
            PartitionNumber = Get-RecoveryStorageProperty -InputObject $partition -Name 'PartitionNumber'
            Guid            = $partitionGuid
            Type            = Get-RecoveryStorageProperty -InputObject $partition -Name 'Type'
            GptType         = Get-RecoveryStorageProperty -InputObject $partition -Name 'GptType'
            SizeBytes       = $size
            OffsetBytes     = $offset
            DriveLetter     = $driveLetter
            AccessPaths     = @(ConvertTo-RecoveryStringArray `
                (Get-RecoveryStorageProperty -InputObject $partition -Name 'AccessPaths'))
            MbrType         = Get-RecoveryStorageProperty -InputObject $partition -Name 'MbrType'
            PartitionRole   = $role
            IsActive        = Get-RecoveryStorageProperty -InputObject $partition -Name 'IsActive'
            IsBoot          = Get-RecoveryStorageProperty -InputObject $partition -Name 'IsBoot'
            IsHidden        = Get-RecoveryStorageProperty -InputObject $partition -Name 'IsHidden'
            NoDefaultDriveLetter = Get-RecoveryStorageProperty -InputObject $partition -Name 'NoDefaultDriveLetter'
            IsOffline       = Get-RecoveryStorageProperty -InputObject $partition -Name 'IsOffline'
            IsReadOnly      = $readOnly
            ReadOnlyAssessmentSource = $readOnlySource
            IsSystem        = Get-RecoveryStorageProperty -InputObject $partition -Name 'IsSystem'
            TechnicianProtected = Get-RecoveryStorageProperty `
                -InputObject $partition -Name 'TechnicianProtected'
            FileSystem      = if ($null -ne $volumeRecord) {
                Get-RecoveryStorageProperty -InputObject $volumeRecord -Name 'FileSystem'
            } else { $null }
            FileSystemLabel = if ($null -ne $volumeRecord) {
                Get-RecoveryStorageProperty -InputObject $volumeRecord -Name 'FileSystemLabel'
            } else { $null }
            SizeRemainingBytes = if ($null -ne $volumeRecord) {
                Get-RecoveryStorageProperty -InputObject $volumeRecord -Name 'SizeRemaining'
            } else { $null }
            VolumePath      = if ($null -ne $volumeRecord) {
                Get-RecoveryStorageProperty -InputObject $volumeRecord -Name 'Path'
            } else { $null }
            VolumeHealthStatus = if ($null -ne $volumeRecord) {
                Get-RecoveryStorageProperty -InputObject $volumeRecord -Name 'HealthStatus'
            } else { $null }
            VolumeOperationalStatus = if ($null -ne $volumeRecord) {
                @(ConvertTo-RecoveryStringArray (Get-RecoveryStorageProperty `
                    -InputObject $volumeRecord -Name 'OperationalStatus'))
            } else { @() }
        }
    }
}


function Get-RecoveryWindowsInstallation {
    <#
    .SYNOPSIS
    Discovers offline Windows installations using read-only filesystem checks.

    .PARAMETER SearchRoot
    Optional explicit roots to inspect. When omitted, all access paths returned
    by partition discovery are inspected. No drive letter is assumed.
    #>
    [CmdletBinding()]
    param (
        [string[]]$SearchRoot,

        [object]$Inventory
    )

    $candidates = New-Object System.Collections.Generic.List[object]
    if ($PSBoundParameters.ContainsKey('SearchRoot')) {
        foreach ($root in $SearchRoot) {
            $candidates.Add([pscustomobject]@{
                    RootPath        = $root
                    DiskNumber      = $null
                    PartitionNumber = $null
                    PartitionStableId = $null
                    DiskStableId = $null
                })
        }
    }
    else {
        if ($null -eq $Inventory) { $Inventory = Get-RecoveryStorageInventory }
        foreach ($partition in @($Inventory.Partitions)) {
            $disks = @($Inventory.Disks | Where-Object { $_.DiskNumber -eq $partition.DiskNumber })
            foreach ($accessPath in $partition.AccessPaths) {
                $candidates.Add([pscustomobject]@{
                        RootPath        = $accessPath
                        DiskNumber      = $partition.DiskNumber
                        PartitionNumber = $partition.PartitionNumber
                        PartitionStableId = $partition.StableId
                        DiskStableId = if ($disks.Count -eq 1) { $disks[0].StableId } else { $null }
                    })
            }
        }
    }

    $seen = New-Object 'System.Collections.Generic.HashSet[string]' `
        ([StringComparer]::OrdinalIgnoreCase)

    foreach ($candidate in $candidates) {
        if ([string]::IsNullOrWhiteSpace($candidate.RootPath)) {
            continue
        }

        try {
            $matchingPartitions = @()
            if ($null -ne $Inventory -and $null -ne $Inventory.Partitions) {
                $matchingPartitions = @($Inventory.Partitions | Where-Object {
                        $_.DiskNumber -eq $candidate.DiskNumber -and
                        $_.PartitionNumber -eq $candidate.PartitionNumber
                    })
            }
            $bitLockerAssessment = if ($matchingPartitions.Count -eq 1 -and
                    $null -ne $matchingPartitions[0].PSObject.Properties[
                        'BitLockerAssessment']) {
                $matchingPartitions[0].BitLockerAssessment
            }
            else {
                Get-RecoveryBitLockerAssessment `
                    -MountPoint ([string]$candidate.RootPath)
            }
            if ($bitLockerAssessment.Status -eq 'EncryptedLocked') {
                $candidateKey = if (-not [string]::IsNullOrWhiteSpace(
                        [string]$candidate.PartitionStableId)) {
                    'partition:' + [string]$candidate.PartitionStableId
                }
                else { 'path:' + [string]$candidate.RootPath }
                if (-not $seen.Add($candidateKey)) { continue }
                [pscustomobject]@{
                    RootPath = [string]$candidate.RootPath
                    WindowsPath = $null
                    DiskNumber = $candidate.DiskNumber
                    PartitionNumber = $candidate.PartitionNumber
                    PartitionStableId = $candidate.PartitionStableId
                    DiskStableId = $candidate.DiskStableId
                    SystemHivePath = $null
                    HasSoftwareHive = $false
                    WindowsPresence = 'UnknownLockedVolume'
                    IsAccessible = $false
                    BitLockerAssessment = $bitLockerAssessment
                }
                continue
            }
            $windowsPath = Join-Path $candidate.RootPath 'Windows'
            $configPath = Join-Path $windowsPath 'System32\Config'
            $systemHivePath = Join-Path $configPath 'SYSTEM'
            $softwareHivePath = Join-Path $configPath 'SOFTWARE'

            if (-not (Test-Path -LiteralPath $windowsPath -PathType Container)) {
                continue
            }

            if (-not (Test-Path -LiteralPath $systemHivePath -PathType Leaf)) {
                continue
            }

            $candidateKey = if (-not [string]::IsNullOrWhiteSpace(
                    [string]$candidate.PartitionStableId)) {
                'partition:' + [string]$candidate.PartitionStableId
            }
            else {
                'path:' + [string]$candidate.RootPath
            }
            if (-not $seen.Add($candidateKey)) { continue }

            [pscustomobject]@{
                RootPath         = [string]$candidate.RootPath
                WindowsPath      = $windowsPath
                DiskNumber       = $candidate.DiskNumber
                PartitionNumber  = $candidate.PartitionNumber
                PartitionStableId = $candidate.PartitionStableId
                DiskStableId = $candidate.DiskStableId
                SystemHivePath   = $systemHivePath
                HasSoftwareHive  = Test-Path `
                    -LiteralPath $softwareHivePath `
                    -PathType Leaf
                WindowsPresence = 'Confirmed'
                IsAccessible = $true
                BitLockerAssessment = $bitLockerAssessment
            }
        }
        catch {
            Write-Verbose `
                "Unable to inspect Windows candidate '$($candidate.RootPath)': $($_.Exception.Message)"
        }
    }
}


function Get-RecoveryImageFile {
    <#
    .SYNOPSIS
    Discovers native Windows image files beneath explicitly supplied roots.

    .DESCRIPTION
    Finds WIM, ESD, and split-WIM files. Search roots are always explicit so
    image discovery never implies a source or target selection.

    .PARAMETER SearchRoot
    One or more existing directories or image files to inspect.

    .PARAMETER Recurse
    Searches beneath supplied directories. Reparse-point traversal behavior is
    controlled by the host filesystem provider.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string[]]$SearchRoot,

        [switch]$Recurse
    )

    $supportedExtensions = @{
        '.wim' = 'WIM'
        '.esd' = 'ESD'
        '.swm' = 'SplitWIM'
    }
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' `
        ([StringComparer]::OrdinalIgnoreCase)

    foreach ($root in $SearchRoot) {
        if (-not (Test-Path -LiteralPath $root)) {
            Write-Warning "Image search root does not exist: $root"
            continue
        }

        $rootItem = Get-Item -LiteralPath $root -ErrorAction Stop
        if ($rootItem.PSIsContainer) {
            $parameters = @{
                LiteralPath = $rootItem.FullName
                File        = $true
                ErrorAction = 'SilentlyContinue'
            }
            if ($Recurse) {
                $parameters.Recurse = $true
            }

            $items = @(Get-ChildItem @parameters)
        }
        else {
            $items = @($rootItem)
        }

        foreach ($item in $items) {
            $extension = [string]$item.Extension
            if (-not $supportedExtensions.ContainsKey($extension)) {
                continue
            }

            if (-not $seen.Add([string]$item.FullName)) {
                continue
            }

            [pscustomobject]@{
                Path             = [string]$item.FullName
                Name             = [string]$item.Name
                ImageType        = $supportedExtensions[$extension]
                SizeBytes        = [UInt64]$item.Length
                LastWriteTimeUtc = $item.LastWriteTimeUtc
            }
        }
    }
}


function Get-RecoveryStorageInventory {
    <#
    .SYNOPSIS
    Returns a point-in-time read-only disk and partition inventory.
    #>
    [CmdletBinding()]
    param (
        [switch]$IncludeProtectionAssessment
    )

    $disks = @(Get-RecoveryDisk)
    $partitions = @(Get-RecoveryPartition)
    foreach ($partition in $partitions) {
        $parents = @($disks | Where-Object DiskNumber -eq $partition.DiskNumber)
        $parentId = if ($parents.Count -eq 1) { $parents[0].StableId } else { $null }
        $identityKind = if (-not [string]::IsNullOrWhiteSpace(
                [string]$partition.StableId)) { 'Guid' } else { $null }
        if ([string]::IsNullOrWhiteSpace([string]$partition.StableId) -and
                -not [string]::IsNullOrWhiteSpace([string]$parentId)) {
            $partition.StableId = New-RecoveryDerivedMbrPartitionIdentity `
                -ParentDiskStableId ([string]$parentId) -Partition $partition
            $partition.IdentityIsNative = $false
            $identityKind = 'DerivedMbrPartition'
        }
        $flags = New-Object System.Collections.Generic.List[string]
        $protectedReasons = New-Object System.Collections.Generic.List[string]
        if ([string]::IsNullOrWhiteSpace([string]$partition.StableId)) { $flags.Add('MissingStableIdentity') }
        if ([string]::IsNullOrWhiteSpace([string]$parentId)) { $flags.Add('MissingParentDiskStableIdentity') }
        if ($null -eq $partition.SizeBytes -or [UInt64]$partition.SizeBytes -eq 0) { $flags.Add('ZeroSize') }
        if ($partition.IsOffline -eq $true) { $flags.Add('Offline') }
        if ($partition.IsReadOnly -eq $true) { $flags.Add('ReadOnly') }
        $isStructural = [string]$partition.PartitionRole -in @(
            'EfiSystem', 'MicrosoftReserved', 'WindowsRecovery', 'OemOrReserved')
        $volumeObserved = -not [string]::IsNullOrWhiteSpace(
            [string]$partition.FileSystem) -or
            -not [string]::IsNullOrWhiteSpace(
                [string]$partition.VolumeHealthStatus) -or
            @($partition.VolumeOperationalStatus).Count -gt 0
        if (-not $isStructural) {
            if ([string]::IsNullOrWhiteSpace([string]$partition.FileSystem)) {
                $flags.Add('NoFileSystem')
            }
            if ([string]::IsNullOrWhiteSpace([string]$partition.VolumeHealthStatus)) {
                $flags.Add('VolumeHealthUnknown')
            }
            elseif ([string]$partition.VolumeHealthStatus -ne 'Healthy') {
                $flags.Add('VolumeHealthNotHealthy')
            }
            if (-not (Test-RecoveryHealthyOperationalStatus `
                    $partition.VolumeOperationalStatus)) {
                $flags.Add('VolumeOperationalStatusNotHealthy')
            }
        }
        elseif ($volumeObserved -and
                -not [string]::IsNullOrWhiteSpace(
                    [string]$partition.VolumeHealthStatus) -and
                [string]$partition.VolumeHealthStatus -ne 'Healthy') {
            $flags.Add('VolumeHealthNotHealthy')
        }
        $volumeSemanticState = if (-not $volumeObserved -and
                [string]$partition.PartitionRole -in @(
                    'MicrosoftReserved', 'OemOrReserved')) { 'NotApplicable' }
            elseif (-not $volumeObserved -and $isStructural) {
                'NotObservedStructuralPartition'
            }
            elseif ([string]::IsNullOrWhiteSpace([string]$partition.FileSystem)) {
                'MissingFileSystem'
            }
            elseif ('VolumeHealthNotHealthy' -in $flags) { 'Degraded' }
            else { 'Healthy' }
        if ($parents.Count -eq 1 -and $parents[0].IsInternal -eq $true) {
            $protectedReasons.Add('InternalDisk')
        }
        if ($partition.IsBoot -eq $true -or $partition.IsSystem -eq $true -or
                [string]$partition.PartitionRole -eq 'EfiSystem') {
            $protectedReasons.Add('BootCritical')
        }
        if ([string]$partition.PartitionRole -eq 'WindowsRecovery') {
            $protectedReasons.Add('ContainsRecoveryEnvironment')
        }
        if ([string]$partition.PartitionRole -in @(
                'MicrosoftReserved', 'OemOrReserved')) {
            $protectedReasons.Add('ReservedPartition')
        }
        if ($partition.TechnicianProtected -eq $true) {
            $protectedReasons.Add('TechnicianDefined')
        }
        $bitLocker = $null
        $accessPaths = @($partition.AccessPaths | Where-Object {
                -not [string]::IsNullOrWhiteSpace([string]$_)
            })
        if ($IncludeProtectionAssessment -and $accessPaths.Count -gt 0) {
            $bitLocker = Get-RecoveryBitLockerAssessment `
                -MountPoint ([string]$accessPaths[0])
            if ([string]$bitLocker.Status -in @(
                    'EncryptedLocked', 'EncryptedUnlocked', 'ProtectionSuspended')) {
                $protectedReasons.Add('BitLockerEncrypted')
            }
        }
        $addressable = -not [string]::IsNullOrWhiteSpace(
                [string]$partition.StableId) -and
            -not [string]::IsNullOrWhiteSpace([string]$parentId) -and
            $null -ne $partition.SizeBytes -and [UInt64]$partition.SizeBytes -gt 0 -and
            $partition.IsOffline -ne $true -and $partition.IsReadOnly -ne $true
        Add-Member -InputObject $partition -NotePropertyName ParentDiskStableId -NotePropertyValue $parentId -Force
        Add-Member -InputObject $partition -NotePropertyName IdentityKind -NotePropertyValue $identityKind -Force
        Add-Member -InputObject $partition -NotePropertyName VolumeSemanticState -NotePropertyValue $volumeSemanticState -Force
        Add-Member -InputObject $partition -NotePropertyName BitLockerAssessment -NotePropertyValue $bitLocker -Force
        Add-Member -InputObject $partition -NotePropertyName SafetyFlags -NotePropertyValue $flags.ToArray() -Force
        Add-Member -InputObject $partition -NotePropertyName AddressableForMutation -NotePropertyValue $addressable -Force
        Add-Member -InputObject $partition -NotePropertyName ProtectedReasons -NotePropertyValue $protectedReasons.ToArray() -Force
        Add-Member -InputObject $partition -NotePropertyName IsEligibleForGuardedMutation -NotePropertyValue ($addressable -and $flags.Count -eq 0 -and $protectedReasons.Count -eq 0) -Force
    }

    $inventory = [pscustomobject]@{
        DetectedAtUtc            = Get-RecoveryUtcNow
        StorageCmdletsAvailable  = (
            (Test-RecoveryStorageCommand -Name 'Get-Disk') -and
            (Test-RecoveryStorageCommand -Name 'Get-Partition')
        )
        Disks                    = $disks
        Partitions               = $partitions
    }
    $windowsInstallations = @()
    if ($IncludeProtectionAssessment) {
        $windowsInstallations = @(Get-RecoveryWindowsInstallation `
            -Inventory $inventory)
    }
    foreach ($installation in $windowsInstallations) {
        foreach ($partition in @($partitions | Where-Object {
                    $_.StableId -eq $installation.PartitionStableId
                })) {
            if ('ContainsDetectedWindowsInstallation' -notin
                    @($partition.ProtectedReasons)) {
                $partition.ProtectedReasons = @($partition.ProtectedReasons) +
                    'ContainsDetectedWindowsInstallation'
                $partition.IsEligibleForGuardedMutation = $false
            }
        }
    }
    foreach ($disk in $disks) {
        $reasons = New-Object System.Collections.Generic.List[string]
        foreach ($reason in @($disk.ProtectedReasons)) { $reasons.Add($reason) }
        $children = @($partitions | Where-Object DiskNumber -eq $disk.DiskNumber)
        if (@($children | Where-Object {
                    'ContainsDetectedWindowsInstallation' -in $_.ProtectedReasons
                }).Count -gt 0) { $reasons.Add('ContainsDetectedWindowsInstallation') }
        if (@($children | Where-Object {
                    'ContainsRecoveryEnvironment' -in $_.ProtectedReasons
                }).Count -gt 0) { $reasons.Add('ContainsRecoveryEnvironment') }
        if (@($children | Where-Object {
                    'BitLockerEncrypted' -in $_.ProtectedReasons
                }).Count -gt 0) { $reasons.Add('BitLockerEncrypted') }
        $disk.ProtectedReasons = @($reasons | Select-Object -Unique)
        $disk.IsEligibleForGuardedMutation = [bool]$disk.AddressableForMutation -and
            @($disk.SafetyFlags).Count -eq 0 -and
            @($disk.ProtectedReasons).Count -eq 0
    }
    $inventory | Add-Member -NotePropertyName WindowsInstallations `
        -NotePropertyValue $windowsInstallations
    $inventory | Add-Member -NotePropertyName ProtectionAssessmentState `
        -NotePropertyValue $(if ($IncludeProtectionAssessment) {
                'Detailed'
            } else {
                'Basic'
            })
    return $inventory
}


function Initialize-RecoveryStorage {
    <#
    .SYNOPSIS
    Performs the initial read-only storage inventory.
    #>
    [CmdletBinding()]
    param()

    return Get-RecoveryStorageInventory
}


Export-ModuleMember -Function @(
    'Get-RecoveryBitLockerAssessment'
    'Get-RecoveryDisk'
    'Get-RecoveryImageFile'
    'Get-RecoveryPartition'
    'Get-RecoveryStorageInventory'
    'Get-RecoveryWindowsInstallation'
    'Initialize-RecoveryStorage'
)
