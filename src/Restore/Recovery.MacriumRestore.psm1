#Requires -Version 5.1
# Restore of Macrium Reflect 8 full disk images (.mrimg) to an explicitly
# selected whole disk. Reading, inspection and planning are read-only. The only
# mutation is the reviewed whole-disk restore. No Macrium software is used; the
# reader is src/Restore/MacriumImage.cs (see docs/macrium-reflect-image.md).
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$srcRoot = Split-Path -Parent $PSScriptRoot
foreach ($module in @('Storage/Recovery.Storage.psd1', 'Core/Operations/Recovery.Core.psd1',
        'Core/Confirmation/Recovery.Confirmation.psd1', 'Core/Journaling/Recovery.Journaling.psd1')) {
    Import-Module (Join-Path $srcRoot $module) -ErrorAction Stop
}

$script:ProviderId = 'macrium.mrimg-reader'
$script:OperationType = 'RestoreMacriumDiskImage'

function Initialize-RecoveryMacriumEngine {
    # Compiles the reader in memory once per session (inbox .NET only).
    if (-not ('Recovery.Macrium.MrimgImage' -as [type])) {
        $source = Join-Path $PSScriptRoot 'MacriumImage.cs'
        # Windows PowerShell 5.1 (.NET Framework) needs System.Xml named; on
        # PowerShell 7 naming references would replace the default set.
        if ($PSVersionTable.PSEdition -eq 'Core') { Add-Type -Path $source -ErrorAction Stop }
        else { Add-Type -Path $source -ReferencedAssemblies 'System.Xml' -ErrorAction Stop }
    }
}

function Open-RecoveryMacriumImageFile {
    # Mockable boundary: opens the image read-only and checks the index checksum.
    param([Parameter(Mandatory)][string]$Path)
    Initialize-RecoveryMacriumEngine
    return [Recovery.Macrium.MrimgImage]::Open($Path)
}

function Get-RecoveryMacriumValue {
    param([AllowNull()][object]$InputObject, [Parameter(Mandatory)][string]$Name, [AllowNull()][object]$Default = $null)
    if ($null -eq $InputObject) { return $Default }
    if ($InputObject -is [Collections.IDictionary]) {
        if ($InputObject.Contains($Name)) { return $InputObject[$Name] }
        return $Default
    }
    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) { return $Default }
    return $property.Value
}

function Assert-RecoveryMacriumImagePath {
    param([Parameter(Mandatory)][string]$Path)
    if ($Path -match '[*?]') { throw 'The image path must name one file, without wildcards.' }
    $full = [IO.Path]::GetFullPath($Path)
    if ([IO.Path]::GetExtension($full) -ine '.mrimg') { throw 'Select a Macrium Reflect image file (.mrimg).' }
    $item = Get-Item -LiteralPath $full -Force -ErrorAction Stop
    if ($item -isnot [IO.FileInfo]) { throw 'The image path does not name a file.' }
    $current = $item
    while ($null -ne $current) {
        if (($current.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Image paths cannot traverse reparse points: $($current.FullName)"
        }
        if ($current -is [IO.FileInfo]) { $current = $current.Directory } else { $current = $current.Parent }
    }
    return $item
}

function ConvertTo-RecoveryMacriumImageSummary {
    param([Parameter(Mandatory)][object]$Image, [Parameter(Mandatory)][IO.FileInfo]$File)
    $partitions = @(foreach ($p in @($Image.Partitions)) {
            $letter = if ([int][char]$p.DriveLetter -eq 0) { '' } else { [string]$p.DriveLetter }
            [pscustomobject][ordered]@{
                Number = [int]$p.Index + 1
                OffsetBytes = [UInt64]$p.StartOffset
                SizeBytes = [UInt64]$p.Length
                FileSystem = [string]$p.FileSystem
                Label = [string]$p.Label
                OriginalDriveLetter = $letter
                GptType = if ($Image.PartitionStyle -eq 'GPT') { $p.GptType.ToString() } else { $null }
                GptName = [string]$p.GptName
                MbrType = [int]$p.MbrType
                Role = Get-RecoveryMacriumPartitionRole -Style $Image.PartitionStyle -GptType $p.GptType -MbrType $p.MbrType
                BlockSizeBytes = [int]$p.BlockSize
                StoredBlocks = [int]$p.StoredBlockCount
                DataBytes = [UInt64]$p.DataBytes
            }
        })
    return [pscustomobject][ordered]@{
        SchemaId = 'winpe-recovery.macrium-image'
        SchemaVersion = '1.0'
        ImagePath = $File.FullName
        FileBytes = [UInt64]$File.Length
        FileLastWriteUtc = $File.LastWriteTimeUtc.ToString('o')
        ImageId = [string]$Image.ImageId
        BackupGuid = [string]$Image.BackupGuid
        ReflectVersion = [string]$Image.ReflectVersion
        FormatVersion = [int]$Image.FormatVersion
        CreatedAtUtc = $Image.CreatedUtc.ToString('o')
        ComputerName = [string]$Image.ComputerName
        IndexMd5 = [string]$Image.MetadataMd5
        SourceDiskModel = [string]$Image.DiskModel
        SourceDiskDescription = [string]$Image.DiskDescription
        PartitionStyle = [string]$Image.PartitionStyle
        DiskGuid = if ($Image.PartitionStyle -eq 'GPT') { $Image.DiskGuid.ToString() } else { $null }
        MbrSignature = ('{0:X8}' -f [UInt32]$Image.MbrSignature)
        BytesPerSector = [int]$Image.BytesPerSector
        OriginalDiskBytes = [UInt64]$Image.OriginalDiskBytes
        RequiredDiskBytes = [UInt64]$Image.RequiredDiskBytes
        RestoreBytes = [UInt64]$Image.RestoreBytes
        StoredBytes = [UInt64]$Image.StoredBytes
        StoredBlocks = [UInt64]$Image.StoredBlockCount
        Partitions = $partitions
        IsSupported = [bool]$Image.IsSupported
        UnsupportedReasons = @($Image.UnsupportedReasons)
        IndexChecksumVerified = $true
        FullVerification = 'NotRun'
    }
}

function Get-RecoveryMacriumPartitionRole {
    param([string]$Style, [Guid]$GptType, [UInt32]$MbrType)
    if ($Style -eq 'GPT') {
        switch ($GptType.ToString().ToLowerInvariant()) {
            'c12a7328-f81f-11d2-ba4b-00a0c93ec93b' { return 'EfiSystem' }
            'e3c9e316-0b5c-4db8-817d-f92df00215ae' { return 'MicrosoftReserved' }
            'ebd0a0a2-b9e5-4433-87c0-68b6b72699c7' { return 'BasicData' }
            'de94bba4-06d1-4d40-a16a-bfd50179d6ac' { return 'Recovery' }
            default { return 'Other' }
        }
    }
    switch ($MbrType) {
        0x07 { return 'BasicData' }
        0x0B { return 'BasicData' }
        0x0C { return 'BasicData' }
        0x27 { return 'Recovery' }
        default { return 'Other' }
    }
}

function Get-RecoveryMacriumImage {
    <#
    .SYNOPSIS
    Read-only summary of one explicitly selected .mrimg file. Checks the
    image's own index checksum; does not read or verify every data block.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$ImagePath)
    $file = Assert-RecoveryMacriumImagePath -Path $ImagePath
    $image = Open-RecoveryMacriumImageFile -Path $file.FullName
    try { return ConvertTo-RecoveryMacriumImageSummary -Image $image -File $file }
    finally { $image.Dispose() }
}

function Write-RecoveryMacriumProgress {
    # One updating line: bar, measured percentage, stage and elapsed time.
    param([string]$Stage, [long]$Done, [long]$Total, [Diagnostics.Stopwatch]$Clock, [switch]$Finish)
    $width = 78
    try { if ([Console]::IsOutputRedirected) { return }; $width = [Math]::Max(40, [Math]::Min(120, [Console]::WindowWidth - 1)) } catch { return }
    $fraction = if ($Total -gt 0) { [Math]::Max(0.0, [Math]::Min(1.0, [double]$Done / [double]$Total)) } else { 0.0 }
    $filled = [int][Math]::Floor(16 * $fraction)
    $line = '[' + ('=' * $filled) + (' ' * (16 - $filled)) + '] ' + ('{0,3:N0}% ' -f [Math]::Floor(100 * $fraction))
    $suffix = ' ' + $Clock.Elapsed.ToString('hh\:mm\:ss')
    $label = $Stage
    $room = [Math]::Max(0, $width - $line.Length - $suffix.Length)
    if ($label.Length -gt $room) { $label = $label.Substring(0, $room) }
    [Console]::Write("`r" + ($line + $label + $suffix).PadRight($width))
    if ($Finish) { [Console]::WriteLine() }
}

function Test-RecoveryMacriumImage {
    <#
    .SYNOPSIS
    Read-only full verification: decodes every stored block and compares it
    with the checksum recorded in the image. Nothing is written anywhere.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$ImagePath, [switch]$Quiet)
    $file = Assert-RecoveryMacriumImagePath -Path $ImagePath
    $image = Open-RecoveryMacriumImageFile -Path $file.FullName
    $clock = [Diagnostics.Stopwatch]::StartNew()
    try {
        $summary = ConvertTo-RecoveryMacriumImageSummary -Image $image -File $file
        $session = Test-RecoveryMacriumOpenImage -Image $image -Quiet:$Quiet
        $summary.FullVerification = 'Passed'
        $summary | Add-Member -NotePropertyName VerifiedBlocks -NotePropertyValue ([UInt64]$session.BlocksChecked)
        $summary | Add-Member -NotePropertyName VerificationSeconds -NotePropertyValue ([Math]::Round($clock.Elapsed.TotalSeconds))
        return $summary
    }
    finally { $image.Dispose() }
}

function Test-RecoveryMacriumOpenImage {
    # Verify using the exact read-only lease that will also supply restore data.
    param([Parameter(Mandatory)][object]$Image, [switch]$Quiet,
        [Threading.CancellationToken]$CancellationToken = [Threading.CancellationToken]::None)
    if (-not $Image.IsSupported) { throw ('This image cannot be verified for restore: ' + (@($Image.UnsupportedReasons) -join ' ')) }
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $session = New-Object Recovery.Macrium.MrimgVerifySession -ArgumentList $Image
    do {
        $CancellationToken.ThrowIfCancellationRequested()
        $done = $session.Step(64MB)
        if (-not $Quiet) { Write-RecoveryMacriumProgress -Stage 'Checking image blocks' -Done $session.DoneBytes -Total $session.TotalBytes -Clock $clock }
    } while (-not $done)
    if (-not $Quiet) { Write-RecoveryMacriumProgress -Stage 'Image check complete' -Done 1 -Total 1 -Clock $clock -Finish }
    return $session
}

function Find-RecoveryMacriumImageFile {
    <#
    .SYNOPSIS
    Read-only search of connected volumes for .mrimg files (volume root and two
    folder levels). Lists choices; never selects one.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Inventory, [ValidateRange(0, 4)][int]$Depth = 2)
    $roots = @(@($Inventory.Partitions) | ForEach-Object {
            @(Get-RecoveryMacriumValue $_ 'AccessPaths' @()) | Where-Object { [string]$_ -match '^[A-Za-z]:\\$' }
        } | Select-Object -Unique)
    $found = New-Object 'System.Collections.Generic.List[object]'
    foreach ($root in $roots) {
        if (-not (Test-Path -LiteralPath $root -PathType Container)) { continue }
        $files = @(Get-ChildItem -LiteralPath $root -Filter '*.mrimg' -File -Recurse -Depth $Depth -Force -ErrorAction SilentlyContinue)
        foreach ($f in $files) {
            $found.Add([pscustomobject][ordered]@{
                    Path = $f.FullName; SizeBytes = [UInt64]$f.Length
                    LastWriteUtc = $f.LastWriteTimeUtc.ToString('yyyy-MM-dd HH:mm') + 'Z'
                    Root = [string]$root
                })
        }
    }
    return @($found.ToArray() | Sort-Object Path)
}

function Get-RecoveryMacriumImageDisk {
    # The disk that holds the image file, when the path is on a local drive letter.
    param([Parameter(Mandatory)][object]$Inventory, [Parameter(Mandatory)][string]$ImagePath)
    $full = [IO.Path]::GetFullPath($ImagePath)
    if ($full -notmatch '^[A-Za-z]:\\') { throw 'Experimental Macrium restore requires an image on a separately inventoried local disk. UNC/network image sources are not qualified.' }
    $root = $full.Substring(0, 3)
    $owners = @(@($Inventory.Partitions) | Where-Object {
            @(Get-RecoveryMacriumValue $_ 'AccessPaths' @()) | Where-Object { [string]$_ -ieq $root }
        })
    if ($owners.Count -ne 1) { throw "The drive holding the image ($root) cannot be matched to exactly one partition, so its disk cannot be protected. Refusing to continue." }
    $disks = @($Inventory.Disks | Where-Object DiskNumber -eq $owners[0].DiskNumber)
    if ($disks.Count -ne 1 -or [string]::IsNullOrWhiteSpace([string]$disks[0].StableId)) { throw 'The image source disk has no unique stable identity.' }
    $partitionId = [string](Get-RecoveryMacriumValue $owners[0] 'StableId' '')
    if ([string]::IsNullOrWhiteSpace($partitionId)) { throw 'The image source partition has no stable identity.' }
    return [pscustomobject]@{ DiskNumber = $disks[0].DiskNumber; DiskStableId = [string]$disks[0].StableId; PartitionStableId = $partitionId; Root = $root }
}

function Get-RecoveryMacriumUnsafeReason {
    # Same rule as Restore: unknown flag values count as unsafe.
    param([Parameter(Mandatory)][object]$Disk)
    foreach ($flag in @('IsBoot', 'IsSystem', 'IsOffline', 'IsReadOnly')) {
        $value = Get-RecoveryMacriumValue $Disk $flag $null
        if ($value -isnot [bool]) { return ('{0} is unknown' -f $flag) }
        if ($value) { return ('{0} is set' -f $flag) }
    }
    if ((Get-RecoveryMacriumValue $Disk 'AddressableForMutation' $false) -ne $true) { return 'it cannot be addressed safely' }
    if (@(Get-RecoveryMacriumValue $Disk 'ProtectedReasons' @()) -contains 'TechnicianDefined') { return 'it is protected' }
    $unhealthy = @(Get-RecoveryMacriumValue $Disk 'Flags' @()) | Where-Object { $_ -match '^Disk(Health|OperationalStatus)' }
    if (@($unhealthy).Count -gt 0) { return ('its health or operational status is unsafe: ' + ($unhealthy -join ', ')) }
    return ''
}

function Get-RecoveryMacriumRestoreTargets {
    <#
    .SYNOPSIS
    Read-only. Lists disks the image could be restored to, and why every other
    disk is excluded. Never selects a target.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Inventory, [Parameter(Mandatory)][object]$Image)
    $imageDisk = Get-RecoveryMacriumImageDisk -Inventory $Inventory -ImagePath $Image.ImagePath
    $twins = @($Inventory.Disks | Where-Object {
        $Image.PartitionStyle -eq 'GPT' -and
        -not [string]::IsNullOrWhiteSpace([string]$Image.DiskGuid) -and
        ([string](Get-RecoveryMacriumValue $_ 'Guid' '')).Trim('{}') -ieq [string]$Image.DiskGuid
    })
    $eligible = New-Object 'System.Collections.Generic.List[object]'
    $excluded = New-Object 'System.Collections.Generic.List[object]'
    foreach ($disk in @($Inventory.Disks)) {
        $number = Get-RecoveryMacriumValue $disk 'DiskNumber' '?'
        $size = [UInt64](Get-RecoveryMacriumValue $disk 'SizeBytes' 0)
        $description = 'Disk {0} {1} {2:N1} GiB' -f $number, [string](Get-RecoveryMacriumValue $disk 'FriendlyName' 'Disk'), ($size / 1GB)
        $own = @(@($Inventory.Partitions) | Where-Object { $_.DiskNumber -eq $disk.DiskNumber })
        $sector = [int](Get-RecoveryMacriumValue $disk 'LogicalSectorSize' 0)
        $reason = ''
        if ([string]::IsNullOrWhiteSpace([string](Get-RecoveryMacriumValue $disk 'StableId' ''))) { $reason = 'it has no stable identity' }
        elseif ($null -ne $imageDisk -and $disk.DiskNumber -eq $imageDisk.DiskNumber) { $reason = 'it holds the image file' }
        elseif (@($own | Where-Object { [string](Get-RecoveryMacriumValue $_ 'FileSystemLabel' '') -ieq 'VTOYEFI' }).Count -gt 0) { $reason = 'it looks like Ventoy boot media' }
        elseif (@($own | Where-Object { @(Get-RecoveryMacriumValue $_ 'ProtectedReasons' @()) -contains 'TechnicianDefined' }).Count -gt 0) { $reason = 'it contains a technician-protected partition' }
        elseif (@($twins | Where-Object DiskNumber -ne $disk.DiskNumber).Count -gt 0) { $reason = 'another connected disk has the image disk GUID; disconnect the original/clone before restoring' }
        else {
            $unsafe = Get-RecoveryMacriumUnsafeReason $disk
            if ($unsafe) { $reason = "not eligible: $unsafe" }
            elseif ($sector -ne [int]$Image.BytesPerSector) { $reason = 'its sector size ({0}) differs from the image ({1})' -f $sector, $Image.BytesPerSector }
            elseif ($size -lt [UInt64]$Image.RequiredDiskBytes) { $reason = 'too small for this image (needs {0:N1} GiB)' -f ([UInt64]$Image.RequiredDiskBytes / 1GB) }
        }
        if ($reason) {
            $excluded.Add([pscustomobject]@{ DiskNumber = $number; Description = $description; Reason = $reason })
            continue
        }
        $eligible.Add([pscustomobject][ordered]@{
                DiskNumber = $disk.DiskNumber; StableId = [string]$disk.StableId; Description = $description
                SizeBytes = $size; PartitionStyle = [string](Get-RecoveryMacriumValue $disk 'PartitionStyle' '')
                BusType = [string](Get-RecoveryMacriumValue $disk 'BusType' ''); SerialNumber = [string](Get-RecoveryMacriumValue $disk 'SerialNumber' '')
                PartitionCount = $own.Count
            })
    }
    return [pscustomobject][ordered]@{ Disks = $eligible.ToArray(); ExcludedDisks = $excluded.ToArray() }
}

function New-RecoveryMacriumTargetSnapshot {
    param([Parameter(Mandatory)][object]$Disk, [object[]]$Partitions = @())
    return [pscustomobject][ordered]@{
        StableId = [string]$Disk.StableId
        DiskNumber = [int]$Disk.DiskNumber
        UniqueId = [string](Get-RecoveryMacriumValue $Disk 'UniqueId' '')
        Guid = [string](Get-RecoveryMacriumValue $Disk 'Guid' '')
        SerialNumber = [string](Get-RecoveryMacriumValue $Disk 'SerialNumber' '')
        FriendlyName = [string](Get-RecoveryMacriumValue $Disk 'FriendlyName' '')
        BusType = [string](Get-RecoveryMacriumValue $Disk 'BusType' '')
        SizeBytes = [UInt64]$Disk.SizeBytes
        LogicalSectorSize = [int](Get-RecoveryMacriumValue $Disk 'LogicalSectorSize' 0)
        PartitionStyle = [string](Get-RecoveryMacriumValue $Disk 'PartitionStyle' '')
        Partitions = @(@($Partitions) | Sort-Object { [UInt64](Get-RecoveryMacriumValue $_ 'OffsetBytes' 0) } | ForEach-Object {
                [pscustomobject][ordered]@{
                    PartitionNumber = $_.PartitionNumber
                    OffsetBytes = [UInt64](Get-RecoveryMacriumValue $_ 'OffsetBytes' 0)
                    SizeBytes = [UInt64](Get-RecoveryMacriumValue $_ 'SizeBytes' 0)
                    FileSystem = [string](Get-RecoveryMacriumValue $_ 'FileSystem' '')
                    Label = [string](Get-RecoveryMacriumValue $_ 'FileSystemLabel' '')
                    AccessPaths = @(@(Get-RecoveryMacriumValue $_ 'AccessPaths' @()) | Where-Object { [string]$_ -match '^[A-Za-z]:\\$' } | ForEach-Object { [string]$_ })
                }
            })
    }
}

function New-RecoveryMacriumRestorePlan {
    <#
    .SYNOPSIS
    Read-only plan to restore one .mrimg to one explicitly selected disk. The
    plan lists every existing partition that will be destroyed.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ImagePath,
        [Parameter(Mandatory)][string]$TargetDiskStableId,
        [Guid]$OperationId = [Guid]::NewGuid(),
        [object]$Inventory
    )
    if ([string]::IsNullOrWhiteSpace($TargetDiskStableId)) { throw 'An explicitly selected target disk is required.' }
    $image = Get-RecoveryMacriumImage -ImagePath $ImagePath
    if (-not $image.IsSupported) { throw ('This image cannot be restored: ' + (@($image.UnsupportedReasons) -join ' ')) }
    if ($null -eq $Inventory) { $Inventory = Get-RecoveryStorageInventory }
    $targets = Get-RecoveryMacriumRestoreTargets -Inventory $Inventory -Image $image
    $named = @(@($Inventory.Disks) | Where-Object { [string](Get-RecoveryMacriumValue $_ 'StableId' '') -eq $TargetDiskStableId })
    if ($named.Count -ne 1) { throw 'The selected target disk cannot be identified uniquely.' }
    $disk = $named[0]
    if (@($targets.Disks | Where-Object { $_.StableId -eq $TargetDiskStableId }).Count -ne 1) {
        $why = @($targets.ExcludedDisks | Where-Object { $_.DiskNumber -eq $disk.DiskNumber } | ForEach-Object { $_.Reason })
        if ($why.Count -gt 0) { throw ('The selected disk cannot receive this image: ' + $why[0]) }
        throw 'The selected disk is not an eligible restore target.'
    }
    $own = @(@($Inventory.Partitions) | Where-Object { $_.DiskNumber -eq $disk.DiskNumber })
    $snapshot = New-RecoveryMacriumTargetSnapshot -Disk $disk -Partitions $own
    $warnings = New-Object 'System.Collections.Generic.List[string]'
    $warnings.Add('EXPERIMENTAL: native Macrium restore and Windows boot are not yet qualified. Use a disposable spare disk for this test.')
    $warnings.Add('Every partition on the selected disk is destroyed and replaced by the image''s partitions at their original positions.')
    if ([UInt64]$disk.SizeBytes -gt [UInt64]$image.OriginalDiskBytes -and $image.PartitionStyle -eq 'GPT') {
        $warnings.Add(('The target is {0:N1} GiB larger than the original disk; the extra space stays unallocated after the last partition.' -f (([UInt64]$disk.SizeBytes - [UInt64]$image.OriginalDiskBytes) / 1GB)))
    }
    if ($image.PartitionStyle -eq 'GPT' -and -not [string]::IsNullOrWhiteSpace([string]$image.DiskGuid)) {
        $twins = @(@($Inventory.Disks) | Where-Object {
                $_.DiskNumber -ne $disk.DiskNumber -and
                ([string](Get-RecoveryMacriumValue $_ 'Guid' '')).Trim('{}') -ieq ([string]$image.DiskGuid)
            })
        if ($twins.Count -gt 0) {
            $warnings.Add(('Disk {0} carries the same disk ID as this image (probably the original disk). Disconnect one of them before starting Windows, or Windows may change an ID and the restored system may not boot.' -f (@($twins | ForEach-Object { $_.DiskNumber }) -join ', ')))
        }
    }
    $warnings.Add('Disk and partition IDs are restored exactly as captured, so Windows and its boot entries find their volumes again.')
    $parameters = [ordered]@{
        Source = Get-RecoveryMacriumImageDisk -Inventory $Inventory -ImagePath $image.ImagePath
        Image = [pscustomobject][ordered]@{
            ImagePath = $image.ImagePath; FileBytes = $image.FileBytes; ImageId = $image.ImageId; BackupGuid = $image.BackupGuid
            IndexMd5 = $image.IndexMd5; ReflectVersion = $image.ReflectVersion; CreatedAtUtc = $image.CreatedAtUtc
            ComputerName = $image.ComputerName; PartitionStyle = $image.PartitionStyle; BytesPerSector = $image.BytesPerSector
            OriginalDiskBytes = $image.OriginalDiskBytes; RequiredDiskBytes = $image.RequiredDiskBytes; RestoreBytes = $image.RestoreBytes
            Partitions = @($image.Partitions | ForEach-Object {
                    [pscustomobject][ordered]@{ Number = $_.Number; OffsetBytes = $_.OffsetBytes; SizeBytes = $_.SizeBytes; Role = $_.Role; FileSystem = $_.FileSystem; Label = $_.Label; OriginalDriveLetter = $_.OriginalDriveLetter }
                })
        }
        Target = $snapshot
        DestroysAllExistingData = $true
        VerifyImageBeforeErase = $true
        ReadBackVerification = $true
        RequiredConfirmation = 'Y'
    }
    $target = 'disk {0} (ID {1})' -f $snapshot.DiskNumber, $snapshot.StableId
    return New-RecoveryOperationPlan -OperationId $OperationId -OperationType $script:OperationType -IsMutating $true -ProviderId $script:ProviderId -Parameters $parameters -PlannedMutations @(
        [pscustomobject]@{ Sequence = 1; Action = 'VerifyImage'; Target = $image.ImagePath; Effect = 'None'; Description = 'Read the whole image and check every block against its recorded checksum before anything is erased.' }
        [pscustomobject]@{ Sequence = 2; Action = 'ClearTargetDisk'; Target = $target; Effect = 'Destroys all data'; Description = ('Remove all {0} existing partition(s) and their data from {1}.' -f $snapshot.Partitions.Count, $target) }
        [pscustomobject]@{ Sequence = 3; Action = 'WritePartitions'; Target = $target; Effect = 'Writes data'; Description = 'Write each image partition at its original position.' }
        [pscustomobject]@{ Sequence = 4; Action = 'WritePartitionTable'; Target = $target; Effect = 'Writes data'; Description = ('Write the {0} partition table last, adjusted to the target size.' -f $image.PartitionStyle) }
        [pscustomobject]@{ Sequence = 5; Action = 'VerifyTarget'; Target = $target; Effect = 'None'; Description = 'Read back every written block and compare it with the image checksums, then let Windows rescan the disk.' }
    ) -Warnings $warnings.ToArray()
}

# Mockable native boundaries.
function Invoke-RecoveryMacriumDiskClear { param([int]$DiskNumber) Clear-Disk -Number $DiskNumber -RemoveData -RemoveOEM -Confirm:$false -ErrorAction Stop }
function Invoke-RecoveryMacriumDiskRescan { param([int]$DiskNumber) Update-Disk -Number $DiskNumber -ErrorAction Stop }
function Open-RecoveryMacriumTargetDisk {
    param([int]$DiskNumber)
    Initialize-RecoveryMacriumEngine
    return [Recovery.Macrium.DiskDevice]::OpenForRestore('\\.\PhysicalDrive' + $DiskNumber)
}
function Get-RecoveryMacriumTargetGeometry {
    param([Parameter(Mandatory)][object]$Stream)
    return [pscustomobject]@{ Length = [Recovery.Macrium.DiskDevice]::GetLength($Stream); SectorSize = [Recovery.Macrium.DiskDevice]::GetSectorSize($Stream); DiskNumber = [Recovery.Macrium.DiskDevice]::GetDeviceNumber($Stream) }
}
function Complete-RecoveryMacriumTargetDisk {
    param([Parameter(Mandatory)][object]$Stream)
    [Recovery.Macrium.DiskDevice]::RefreshPartitionTable($Stream)
}
function Test-RecoveryMacriumWinPE { Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT' }

function Assert-RecoveryMacriumRestoredLayout {
    # Separate post-rescan check; raw read-back alone cannot certify OS inventory.
    param([Parameter(Mandatory)][object]$Target, [Parameter(Mandatory)][object]$Image)
    $inventory = Get-RecoveryStorageInventory
    $disks = @($inventory.Disks | Where-Object DiskNumber -eq $Target.DiskNumber)
    if ($disks.Count -ne 1) { throw 'The restored disk is missing or ambiguous after rescan.' }
    $disk = $disks[0]
    foreach ($field in @('SizeBytes','LogicalSectorSize','UniqueId','SerialNumber')) {
        if ([string](Get-RecoveryMacriumValue $disk $field '') -cne [string]$Target.$field) { throw "The restored disk identity or geometry changed after rescan ($field)." }
    }
    $guid = ([string](Get-RecoveryMacriumValue $disk 'Guid' '')).Trim('{}')
    if ($guid -ine $Image.DiskGuid.ToString()) { throw 'The restored GPT disk GUID does not match the image after rescan.' }
    $twins = @($inventory.Disks | Where-Object {
        $_.DiskNumber -ne $Target.DiskNumber -and ([string](Get-RecoveryMacriumValue $_ 'Guid' '')).Trim('{}') -ieq $guid
    })
    if ($twins.Count -gt 0) { throw 'Another disk now has the restored disk GUID; inspect and disconnect the duplicate before booting.' }
    $parts = @($inventory.Partitions | Where-Object DiskNumber -eq $Target.DiskNumber)
    if ($parts.Count -ne @($Image.Partitions).Count) { throw 'The restored partition count differs from the image after rescan.' }
    foreach ($expected in $Image.Partitions) {
        $found = @($parts | Where-Object { ([string]$_.StableId).Trim('{}') -ieq $expected.GptId.ToString() })
        if ($found.Count -ne 1 -or [UInt64]$found[0].OffsetBytes -ne [UInt64]$expected.StartOffset -or [UInt64]$found[0].SizeBytes -ne [UInt64]$expected.Length) {
            throw 'A restored partition identity or extent differs from the image after rescan.'
        }
    }
}

function Assert-RecoveryMacriumTargetUnchanged {
    param([Parameter(Mandatory)][object]$Expected, [Parameter(Mandatory)][object]$Inventory, [switch]$ExpectEmpty)
    $named = @(@($Inventory.Disks) | Where-Object { [string](Get-RecoveryMacriumValue $_ 'StableId' '') -eq $Expected.StableId })
    if ($named.Count -ne 1) { throw 'The selected target disk can no longer be identified uniquely. Nothing more was changed.' }
    $disk = $named[0]
    foreach ($field in @('DiskNumber', 'UniqueId', 'SerialNumber', 'SizeBytes', 'LogicalSectorSize', 'BusType')) {
        if ([string](Get-RecoveryMacriumValue $disk $field '') -cne [string]$Expected.$field) { throw "The selected target disk changed ($field). Nothing more was changed." }
    }
    $unsafe = Get-RecoveryMacriumUnsafeReason $disk
    if ($unsafe) { throw "The selected target disk is no longer eligible: $unsafe." }
    $own = @(@($Inventory.Partitions) | Where-Object { $_.DiskNumber -eq $disk.DiskNumber })
    if ($ExpectEmpty) {
        if ($own.Count -ne 0) { throw 'The target disk still has partitions after clearing. The restore was not started.' }
        return $disk
    }
    $now = New-RecoveryMacriumTargetSnapshot -Disk $disk -Partitions $own
    if ((ConvertTo-Json $now.Partitions -Depth 6 -Compress) -cne (ConvertTo-Json @($Expected.Partitions) -Depth 6 -Compress) -or
            $now.PartitionStyle -cne $Expected.PartitionStyle -or $now.Guid -cne $Expected.Guid) {
        throw 'The target disk''s partitions changed after review. Nothing was changed; review the restore again.'
    }
    return $disk
}

function Invoke-RecoveryMacriumRestore {
    <#
    .SYNOPSIS
    Executes one reviewed whole-disk restore of a .mrimg. Requires the unchanged
    plan, its confirmation challenge and the displayed answer. Revalidates the
    image and the target before erasing, writes partition data before the
    partition table, and reads every written block back.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Plan,
        [Parameter(Mandatory)][object]$Challenge,
        [Parameter(Mandatory)][Guid]$ConfirmedPlanId,
        [Parameter(Mandatory)][string]$ConfirmationText,
        [Threading.CancellationToken]$CancellationToken = [Threading.CancellationToken]::None
    )
    if ($Plan.OperationType -ne $script:OperationType -or $Plan.ProviderId -ne $script:ProviderId -or $Plan.IsMutating -ne $true) { throw 'Unsupported Macrium restore plan.' }
    [void](Test-RecoveryOperationConfirmation -OperationPlan $Plan -Challenge $Challenge -ConfirmedPlanId $ConfirmedPlanId -ConfirmationText $ConfirmationText)
    if (-not (Test-RecoveryMacriumWinPE)) { throw 'Restoring a disk image requires WinPE.' }
    $p = $Plan.Parameters
    $inventory = Get-RecoveryStorageInventory
    $fresh = New-RecoveryMacriumRestorePlan -ImagePath $p.Image.ImagePath -TargetDiskStableId $p.Target.StableId -OperationId $Plan.OperationId -Inventory $inventory
    foreach ($name in @('Source', 'Image', 'Target', 'DestroysAllExistingData', 'VerifyImageBeforeErase', 'ReadBackVerification', 'RequiredConfirmation')) {
        if ((ConvertTo-Json $fresh.Parameters.$name -Depth 12 -Compress) -cne (ConvertTo-Json $p.$name -Depth 12 -Compress)) { throw ('The restore no longer matches what was reviewed (' + $name + '). Nothing was changed.') }
    }
    if ((ConvertTo-Json $fresh.PlannedMutations -Depth 8 -Compress) -cne (ConvertTo-Json $Plan.PlannedMutations -Depth 8 -Compress)) { throw 'Restore steps differ from the supported contract. Nothing was changed.' }
    [void](Assert-RecoveryMacriumTargetUnchanged -Expected $p.Target -Inventory $inventory)

    $clock = [Diagnostics.Stopwatch]::StartNew()
    $journal = New-RecoveryOperationJournal -OperationPlan $Plan -ResumePolicy ReinspectRequired
    $journal = Add-RecoveryOperationCheckpoint -Journal $journal -Event OperationStarted
    $erased = $false
    $image = $null; $stream = $null; $session = $null
    try {
        $journal = Add-RecoveryOperationCheckpoint -Journal $journal -Event MutationStarted -MutationSequence 1
        $image = Open-RecoveryMacriumImageFile -Path $p.Image.ImagePath
        if ([string]$image.MetadataMd5 -ne $p.Image.IndexMd5 -or [UInt64]$image.FileLength -ne [UInt64]$p.Image.FileBytes) { throw 'The image changed after review. Nothing was erased.' }
        [void](Test-RecoveryMacriumOpenImage -Image $image -CancellationToken $CancellationToken)
        $image.ValidateRestoreGeometry([long]$p.Target.SizeBytes, [int]$p.Image.BytesPerSector)
        $journal = Add-RecoveryOperationCheckpoint -Journal $journal -Event MutationCompleted -MutationSequence 1

        $inventory = Get-RecoveryStorageInventory
        $source = Get-RecoveryMacriumImageDisk -Inventory $inventory -ImagePath $p.Image.ImagePath
        if ((ConvertTo-Json $source -Compress) -cne (ConvertTo-Json $p.Source -Compress)) { throw 'The image source disk changed before erase. Nothing was changed.' }
        $held = ConvertTo-RecoveryMacriumImageSummary -Image $image -File (Assert-RecoveryMacriumImagePath $p.Image.ImagePath)
        $eligible = Get-RecoveryMacriumRestoreTargets -Inventory $inventory -Image $held
        if (@($eligible.Disks | Where-Object StableId -eq $p.Target.StableId).Count -ne 1) { throw 'The target is no longer eligible (including disk identity collisions). Nothing was changed.' }
        [void](Assert-RecoveryMacriumTargetUnchanged -Expected $p.Target -Inventory $inventory)
        $CancellationToken.ThrowIfCancellationRequested()
        $journal = Add-RecoveryOperationCheckpoint -Journal $journal -Event MutationStarted -MutationSequence 2
        if (@($p.Target.Partitions).Count -gt 0 -or $p.Target.PartitionStyle -ne 'RAW') {
            $erased = $true
            Invoke-RecoveryMacriumDiskClear -DiskNumber $p.Target.DiskNumber
            $inventory = Get-RecoveryStorageInventory
        }
        [void](Assert-RecoveryMacriumTargetUnchanged -Expected $p.Target -Inventory $inventory -ExpectEmpty)
        $journal = Add-RecoveryOperationCheckpoint -Journal $journal -Event MutationCompleted -MutationSequence 2

        $stream = Open-RecoveryMacriumTargetDisk -DiskNumber $p.Target.DiskNumber
        $erased = $true
        $geometry = Get-RecoveryMacriumTargetGeometry -Stream $stream
        if ([int]$geometry.DiskNumber -ne [int]$p.Target.DiskNumber -or [UInt64]$geometry.Length -ne [UInt64]$p.Target.SizeBytes -or [int]$geometry.SectorSize -ne [int]$p.Image.BytesPerSector) {
            throw 'The opened disk does not match the reviewed target identity, size or sector size.'
        }
        $session = New-Object Recovery.Macrium.MrimgRestoreSession -ArgumentList @($image, $stream, [long]$geometry.Length, [int]$geometry.SectorSize, [bool]$p.ReadBackVerification, $false)
        $active = 3
        $journal = Add-RecoveryOperationCheckpoint -Journal $journal -Event MutationStarted -MutationSequence $active
        do {
            $CancellationToken.ThrowIfCancellationRequested()
            $done = $session.Step(64MB)
            if (($session.Phase -eq 1 -and $active -eq 3) -or ($session.Phase -eq 2 -and $active -eq 4)) {
                $journal = Add-RecoveryOperationCheckpoint -Journal $journal -Event MutationCompleted -MutationSequence $active
                $active++
                $journal = Add-RecoveryOperationCheckpoint -Journal $journal -Event MutationStarted -MutationSequence $active
            }
            Write-RecoveryMacriumProgress -Stage $session.Stage -Done $session.DoneBytes -Total $session.TotalBytes -Clock $clock
        } while (-not $done)
        Write-RecoveryMacriumProgress -Stage 'Restore complete' -Done 1 -Total 1 -Clock $clock -Finish
        Complete-RecoveryMacriumTargetDisk -Stream $stream
        $written = [UInt64]$session.WrittenBytes; $checked = [UInt64]$session.VerifiedBytes
        $stream.Dispose(); $stream = $null
        Invoke-RecoveryMacriumDiskRescan -DiskNumber $p.Target.DiskNumber
        Assert-RecoveryMacriumRestoredLayout -Target $p.Target -Image $image
        $journal = Add-RecoveryOperationCheckpoint -Journal $journal -Event MutationCompleted -MutationSequence 5
        $journal = Add-RecoveryOperationCheckpoint -Journal $journal -Event OperationCompleted
        return [pscustomobject][ordered]@{
            SchemaId = 'winpe-recovery.macrium-restore-result'
            SchemaVersion = '1.0'
            OperationId = $Plan.OperationId
            ImagePath = $p.Image.ImagePath
            ImageId = $p.Image.ImageId
            TargetDiskStableId = $p.Target.StableId
            TargetDiskNumber = $p.Target.DiskNumber
            PartitionsRestored = @($p.Image.Partitions).Count
            WrittenBytes = $written
            ReadBackVerifiedBytes = $checked
            ElapsedSeconds = [Math]::Round($clock.Elapsed.TotalSeconds)
            BootTested = $false
            Journal = $journal
        }
    }
    catch {
        $message = $_.Exception.Message
        if ($journal.State -eq 'Running') { $journal = Add-RecoveryOperationCheckpoint -Journal $journal -Event OperationFailed -ErrorCode 'Macrium.RestoreFailed' }
        if ($erased) { $message = 'The restore stopped after target mutation began: ' + $message + ' The image file is unchanged. Reinspect the target before reviewing another restore attempt.' }
        $failure = [InvalidOperationException]::new($message, $_.Exception)
        $failure.Data['RecoveryJournal'] = $journal
        $failure.Data['TargetMutationStarted'] = $erased
        throw $failure
    }
    finally {
        if ($null -ne $stream) { $stream.Dispose() }
        if ($null -ne $session) { $session.Dispose() }
        if ($null -ne $image) { $image.Dispose() }
    }
}

Export-ModuleMember -Function @(
    'Get-RecoveryMacriumImage'
    'Test-RecoveryMacriumImage'
    'Find-RecoveryMacriumImageFile'
    'Get-RecoveryMacriumRestoreTargets'
    'New-RecoveryMacriumRestorePlan'
    'Invoke-RecoveryMacriumRestore'
)
