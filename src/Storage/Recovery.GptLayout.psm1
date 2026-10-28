#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'Recovery.Storage.psd1') -ErrorAction Stop

function Initialize-RecoveryGptLayoutNative {
    if ($null -ne ('RecoveryPlatform.GptLayoutReaderV1' -as [type])) { return }
    # Original interop declarations for the documented Windows API; no SDK code
    # or dependency is bundled. See docs/gpt-layout-inspection.md for ABI sources.
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
namespace RecoveryPlatform {
    public static class GptLayoutReaderV1 {
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
        private static extern SafeFileHandle CreateFileW(string name, uint access,
            uint sharing, IntPtr security, uint disposition, uint flags, IntPtr template);
        [DllImport("kernel32.dll", ExactSpelling=true, SetLastError=true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool DeviceIoControl(SafeFileHandle handle, uint code,
            IntPtr input, uint inputBytes, [Out] byte[] output, uint outputBytes,
            out uint returned, IntPtr overlapped);
        public static byte[] ReadLayout(int diskNumber) {
            if (diskNumber < 0) throw new ArgumentOutOfRangeException("diskNumber");
            // GENERIC_READ only, FILE_SHARE_READ | FILE_SHARE_WRITE, OPEN_EXISTING.
            // There is no write access, caller-selected IOCTL, input buffer or
            // layout-setting API in this interop surface.
            using (SafeFileHandle handle = CreateFileW(@"\\.\PhysicalDrive" + diskNumber,
                0x80000000u, 3u, IntPtr.Zero, 3u, 0u, IntPtr.Zero)) {
                if (handle.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error());
                for (int length = 65536; length <= 1048576; length *= 2) {
                    byte[] buffer = new byte[length];
                    uint returned;
                    // CTL_CODE(FILE_DEVICE_DISK, 0x0014, METHOD_BUFFERED, FILE_ANY_ACCESS)
                    if (DeviceIoControl(handle, 0x00070050u, IntPtr.Zero, 0u,
                        buffer, (uint)buffer.Length, out returned, IntPtr.Zero)) {
                        if (returned < 48 || returned > buffer.Length)
                            throw new InvalidOperationException("Invalid native layout response length.");
                        Array.Resize(ref buffer, (int)returned);
                        return buffer;
                    }
                    int error = Marshal.GetLastWin32Error();
                    if (error != 122 && error != 234) throw new Win32Exception(error);
                }
                throw new InvalidOperationException("Native disk layout exceeds the 1 MiB query limit.");
            }
        }
    }
}
'@ -ErrorAction Stop
}

function Invoke-RecoveryGptLayoutQuery {
    [CmdletBinding()]
    param([Parameter(Mandatory)][ValidateRange(0,[int]::MaxValue)][int]$DiskNumber)
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
        throw 'Native GPT layout inspection requires Windows.'
    }
    Initialize-RecoveryGptLayoutNative
    return ,([RecoveryPlatform.GptLayoutReaderV1]::ReadLayout($DiskNumber))
}

function Get-GptLayoutValue {
    param([object]$Record,[string]$Name)
    if ($null -eq $Record) { return $null }
    $property = $Record.PSObject.Properties[$Name]
    if ($null -ne $property) { return $property.Value }
    return $null
}

function ConvertTo-GptLayoutGuid {
    param([object]$Value)
    [Guid]$guid = [Guid]::Empty
    if (-not [Guid]::TryParse([string]$Value,[ref]$guid) -or $guid -eq [Guid]::Empty) {
        throw 'GPT metadata requires nonempty native GUIDs.'
    }
    return $guid.ToString('D')
}

function Read-GptLayoutGuid {
    param([byte[]]$Bytes,[int]$Offset)
    $guidBytes = New-Object byte[] 16
    [Array]::Copy($Bytes,$Offset,$guidBytes,0,16)
    return (New-Object Guid -ArgumentList (,$guidBytes)).ToString('D')
}

function ConvertFrom-RecoveryGptLayoutBuffer {
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowEmptyCollection()][byte[]]$Bytes)
    # Windows winioctl ABI: header 48 bytes, each PARTITION_INFORMATION_EX
    # 144 bytes; GPT union offset 32. The pinned AMD64 profile uses the Windows
    # SDK's 8-byte field alignment. Never parse pointers from a driver response.
    if (-not [BitConverter]::IsLittleEndian -or $Bytes.Length -lt 48 -or $Bytes.Length -gt 1MB) {
        throw 'Unsupported or truncated native GPT layout buffer.'
    }
    if ([BitConverter]::ToUInt32($Bytes,0) -ne 1) { throw 'Native layout is not GPT.' }
    $count = [BitConverter]::ToUInt32($Bytes,4)
    $maximum = [BitConverter]::ToUInt32($Bytes,40)
    if ($count -gt 4096 -or $maximum -eq 0 -or $maximum -gt 4096 -or $count -gt $maximum -or
            (48L + 144L * $count) -gt $Bytes.Length) {
        throw 'Native GPT partition count is invalid, excessive or truncated.'
    }
    $diskGuid = ConvertTo-GptLayoutGuid (Read-GptLayoutGuid $Bytes 8)
    $usableOffset = [BitConverter]::ToInt64($Bytes,24)
    $usableLength = [BitConverter]::ToInt64($Bytes,32)
    if ($usableOffset -lt 0 -or $usableLength -le 0 -or
            ([decimal]$usableOffset + $usableLength) -gt [Int64]::MaxValue) {
        throw 'Native GPT usable bounds are invalid.'
    }
    $records = New-Object 'System.Collections.Generic.List[object]'
    $ids = New-Object 'System.Collections.Generic.HashSet[string]'
    $numbers = New-Object 'System.Collections.Generic.HashSet[uint32]'
    $unicode = New-Object Text.UnicodeEncoding -ArgumentList $false,$false,$true
    for ($index=0; $index -lt $count; $index++) {
        $entry = 48 + 144 * $index
        if ([BitConverter]::ToUInt32($Bytes,$entry) -ne 1) {
            throw 'A native GPT layout contains a non-GPT partition entry.'
        }
        $offset = [BitConverter]::ToInt64($Bytes,$entry+8)
        $size = [BitConverter]::ToInt64($Bytes,$entry+16)
        $number = [BitConverter]::ToUInt32($Bytes,$entry+24)
        $type = Read-GptLayoutGuid $Bytes ($entry+32)
        $id = Read-GptLayoutGuid $Bytes ($entry+48)
        $attributes = [BitConverter]::ToUInt64($Bytes,$entry+64)
        $nameLength = 0
        while ($nameLength -lt 72 -and [BitConverter]::ToUInt16($Bytes,$entry+72+$nameLength) -ne 0) {
            $nameLength += 2
        }
        $name = $unicode.GetString($Bytes,$entry+72,$nameLength)
        if ($type -eq [Guid]::Empty.ToString()) {
            # Skip only demonstrably unused slots, never inaccessible content.
            if ($id -ne [Guid]::Empty.ToString() -or $offset -ne 0 -or $size -ne 0 -or
                    $number -ne 0 -or $attributes -ne 0 -or $name.Length -ne 0) {
                throw 'An unused GPT slot contains nonempty partition metadata.'
            }
            continue
        }
        $id = ConvertTo-GptLayoutGuid $id
        if ($number -eq 0 -or -not $ids.Add($id) -or -not $numbers.Add($number)) {
            throw 'Native GPT partition identities or numbers are missing or ambiguous.'
        }
        if ($offset -lt $usableOffset -or $size -le 0 -or
                ([decimal]$offset + $size) -gt ([decimal]$usableOffset+$usableLength)) {
            throw 'A native GPT partition exceeds the usable bounds or has invalid size.'
        }
        $records.Add([pscustomobject][ordered]@{
                PartitionNumber = $number
                PartitionStableId = $id
                GptType = $type
                OffsetBytes = [UInt64]$offset
                SizeBytes = [UInt64]$size
                GptAttributes = ('0x{0:x16}' -f $attributes)
                Name = $name
            })
    }
    [decimal]$previousEnd = $usableOffset
    foreach ($partition in @($records | Sort-Object OffsetBytes)) {
        if ($partition.OffsetBytes -lt $previousEnd) { throw 'Native GPT partitions overlap.' }
        $previousEnd = [decimal]$partition.OffsetBytes+$partition.SizeBytes
    }
    return [pscustomobject][ordered]@{
        DiskGuid = $diskGuid
        StartingUsableOffsetBytes = [UInt64]$usableOffset
        UsableLengthBytes = [UInt64]$usableLength
        MaximumPartitionCount = $maximum
        ReportedEntryCount = $count
        Partitions = @($records | Sort-Object PartitionNumber)
    }
}

function Get-GptLayoutSelectedDisk {
    param([object]$Inventory,[string]$DiskStableId)
    $disks = @(Get-GptLayoutValue $Inventory 'Disks')
    $matches = @($disks | Where-Object {
            [string](Get-GptLayoutValue $_ 'StableId') -ieq $DiskStableId })
    if ($matches.Count -ne 1) { throw 'The explicit disk stable identity is missing or ambiguous.' }
    $disk = $matches[0]
    $number = Get-GptLayoutValue $disk 'DiskNumber'
    [int]$parsed = 0
    if ($null -eq $number -or -not [int]::TryParse([string]$number,[ref]$parsed) -or $parsed -lt 0 -or
            @($disks | Where-Object { (Get-GptLayoutValue $_ 'DiskNumber') -eq $number }).Count -ne 1) {
        throw 'The selected disk number does not bind uniquely to its stable identity.'
    }
    if ([string](Get-GptLayoutValue $disk 'PartitionStyle') -ne 'GPT') { throw 'The selected disk is not GPT.' }
    [void](ConvertTo-GptLayoutGuid (Get-GptLayoutValue $disk 'Guid'))
    return $disk
}

function Assert-GptLayoutDiscoveryBinding {
    param([object]$Layout,[object]$Inventory,[object]$Disk)
    if ((ConvertTo-GptLayoutGuid (Get-GptLayoutValue $Disk 'Guid')) -ne $Layout.DiskGuid) {
        throw 'Native GPT disk GUID does not match fresh discovery.'
    }
    [UInt64]$diskSize = 0
    $sizeValue = Get-GptLayoutValue $Disk 'SizeBytes'
    if (-not [UInt64]::TryParse([string]$sizeValue,[ref]$diskSize) -or
            ([decimal]$Layout.StartingUsableOffsetBytes+$Layout.UsableLengthBytes) -gt $diskSize) {
        throw 'Native GPT usable bounds do not fit the discovered disk.'
    }
    $logical = [string](Get-GptLayoutValue $Disk 'LogicalSectorSize')
    $physical = [string](Get-GptLayoutValue $Disk 'PhysicalSectorSize')
    if ($logical -notin @('512','4096') -or $physical -notin @('512','4096') -or [int]$physical -lt [int]$logical -or
            $Layout.StartingUsableOffsetBytes % [UInt64]$logical -ne 0 -or
            $Layout.UsableLengthBytes % [UInt64]$logical -ne 0) {
        throw 'GPT metadata requires known supported and aligned sector geometry.'
    }
    $partitions = @(@(Get-GptLayoutValue $Inventory 'Partitions') | Where-Object {
            (Get-GptLayoutValue $_ 'DiskNumber') -eq $Disk.DiskNumber })
    if ($partitions.Count -ne @($Layout.Partitions).Count) { throw 'Native and discovered GPT partition counts differ.' }
    foreach ($partition in $Layout.Partitions) {
        $globalMatches = @(@(Get-GptLayoutValue $Inventory 'Partitions') | Where-Object {
                [Guid]$candidate = [Guid]::Empty
                [Guid]::TryParse([string](Get-GptLayoutValue $_ 'StableId'),[ref]$candidate) -and
                    $candidate.ToString('D') -eq $partition.PartitionStableId })
        if ($globalMatches.Count -ne 1) { throw 'Native partition identity is ambiguous across discovered disks.' }
        $matches = @($partitions | Where-Object {
                (ConvertTo-GptLayoutGuid (Get-GptLayoutValue $_ 'StableId')) -eq $partition.PartitionStableId })
        if ($matches.Count -ne 1) { throw 'Native partition identity does not bind uniquely to discovery.' }
        $match = $matches[0]
        if ((Get-GptLayoutValue $match 'IdentityIsNative') -ne $true -or
                (Get-GptLayoutValue $match 'PartitionNumber') -ne $partition.PartitionNumber -or
                (Get-GptLayoutValue $match 'OffsetBytes') -ne $partition.OffsetBytes -or
                (Get-GptLayoutValue $match 'SizeBytes') -ne $partition.SizeBytes -or
                (ConvertTo-GptLayoutGuid (Get-GptLayoutValue $match 'GptType')) -ne $partition.GptType -or
                $partition.OffsetBytes % [UInt64]$logical -ne 0 -or $partition.SizeBytes % [UInt64]$logical -ne 0) {
            throw 'Native GPT partition identity, geometry or type differs from discovery.'
        }
    }
}

function Get-RecoveryGptDiskLayout {
    <# Read-only layout inspection, never a mutation or backup authorization.
       Stable identity is resolved before opening and checked after the bounded
       query; native disk GUID and every partition must match both snapshots. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DiskStableId)
    if ($DiskStableId -match '^\s|\s$|^[A-Za-z]:?[\\/]?$') { throw 'Use an explicit disk stable identity, not a drive letter.' }
    $before = Get-RecoveryStorageInventory
    $disk = Get-GptLayoutSelectedDisk $before $DiskStableId
    $bytes = Invoke-RecoveryGptLayoutQuery -DiskNumber ([int]$disk.DiskNumber)
    $layout = ConvertFrom-RecoveryGptLayoutBuffer -Bytes $bytes
    Assert-GptLayoutDiscoveryBinding $layout $before $disk
    $after = Get-RecoveryStorageInventory
    $fresh = Get-GptLayoutSelectedDisk $after $DiskStableId
    if ($fresh.DiskNumber -ne $disk.DiskNumber -or $fresh.SizeBytes -ne $disk.SizeBytes -or
            $fresh.LogicalSectorSize -ne $disk.LogicalSectorSize -or $fresh.PhysicalSectorSize -ne $disk.PhysicalSectorSize) {
        throw 'The selected disk identity or geometry changed during native inspection.'
    }
    Assert-GptLayoutDiscoveryBinding $layout $after $fresh
    $result = [pscustomobject][ordered]@{
        SchemaId = 'winpe-recovery.gpt-disk-layout'
        SchemaVersion = '1.0'
        DiskStableId = [string]$fresh.StableId
        DiskGuid = $layout.DiskGuid
        DiskSizeBytes = [UInt64]$fresh.SizeBytes
        LogicalSectorSize = [UInt32]$fresh.LogicalSectorSize
        PhysicalSectorSize = [UInt32]$fresh.PhysicalSectorSize
        StartingUsableOffsetBytes = $layout.StartingUsableOffsetBytes
        UsableLengthBytes = $layout.UsableLengthBytes
        MaximumPartitionCount = $layout.MaximumPartitionCount
        ReportedEntryCount = $layout.ReportedEntryCount
        Partitions = @($layout.Partitions)
        AuthorizesMutation = $false
        ContentVerified = $false
        NativeSource = 'IOCTL_DISK_GET_DRIVE_LAYOUT_EX'
    }
    $algorithm = [Security.Cryptography.SHA256]::Create()
    try {
        $json = $result | ConvertTo-Json -Depth 12 -Compress
        $fingerprint = ([BitConverter]::ToString($algorithm.ComputeHash(
                    [Text.Encoding]::UTF8.GetBytes($json)))).Replace('-','').ToLowerInvariant()
        Add-Member -InputObject $result -NotePropertyName LayoutFingerprint -NotePropertyValue $fingerprint
    }
    finally { $algorithm.Dispose() }
    return $result
}

Export-ModuleMember -Function Get-RecoveryGptDiskLayout
