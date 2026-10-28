#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$srcRoot = Split-Path -Parent $PSScriptRoot
foreach ($dependency in @('Storage/Recovery.Storage.psd1','Storage/Recovery.GptLayout.psd1',
        'Repositories/Recovery.Repositories.psd1','MachineRecovery/Recovery.MachineAssessment.psd1')) {
    Import-Module (Join-Path $srcRoot $dependency) -ErrorAction Stop
}

function Get-PreparationValue {
    param([object]$Record,[string]$Name)
    if ($null -eq $Record) { return $null }
    $property=$Record.PSObject.Properties[$Name]
    if ($null -ne $property) { return $property.Value }
    return $null
}

function Test-PreparationIdentity {
    param([object]$Left,[object]$Right)
    [Guid]$leftGuid=[Guid]::Empty; [Guid]$rightGuid=[Guid]::Empty
    if ([Guid]::TryParse([string]$Left,[ref]$leftGuid) -and [Guid]::TryParse([string]$Right,[ref]$rightGuid)) {
        return $leftGuid -eq $rightGuid
    }
    return -not [string]::IsNullOrWhiteSpace([string]$Left) -and [string]$Left -ieq [string]$Right
}

function Get-PreparationFingerprint {
    param([Parameter(Mandatory)][object]$Record,[string]$ExcludeProperty='')
    $copy=[ordered]@{}
    foreach($property in $Record.PSObject.Properties) {
        if($property.Name -ne $ExcludeProperty) { $copy[$property.Name]=$property.Value }
    }
    $algorithm=[Security.Cryptography.SHA256]::Create()
    try {
        $json=[pscustomobject]$copy | ConvertTo-Json -Depth 24 -Compress
        return ([BitConverter]::ToString($algorithm.ComputeHash([Text.Encoding]::UTF8.GetBytes($json)))).Replace('-','').ToLowerInvariant()
    }
    finally { $algorithm.Dispose() }
}

function Get-PreparationBytes {
    param([object]$Value,[string]$Name)
    [UInt64]$bytes=0
    if($null -eq $Value -or -not [UInt64]::TryParse([string]$Value,[ref]$bytes)) {
        throw "Machine preparation requires a known nonnegative $Name."
    }
    return $bytes
}

function Get-PreparationDisk {
    param([object]$Inventory,[string]$StableId)
    $disks=@(Get-PreparationValue $Inventory 'Disks')
    $matches=@($disks | Where-Object { Test-PreparationIdentity (Get-PreparationValue $_ 'StableId') $StableId })
    if($matches.Count -ne 1) { throw 'A selected disk stable identity is missing or ambiguous.' }
    $disk=$matches[0]
    $number=Get-PreparationValue $disk 'DiskNumber'
    [int]$parsed=0
    if($null -eq $number -or -not [int]::TryParse([string]$number,[ref]$parsed) -or $parsed -lt 0 -or
            @($disks | Where-Object { (Get-PreparationValue $_ 'DiskNumber') -eq $number }).Count -ne 1) {
        throw 'The selected disk does not bind uniquely to its native disk number.'
    }
    return $disk
}

function Assert-PreparationRepositoryState {
    param([object]$Disk,[object]$Partition)
    foreach($record in @($Disk,$Partition)) {
        foreach($flag in @('IsBoot','IsSystem','IsOffline','IsReadOnly')) {
            $value=Get-PreparationValue $record $flag
            if($value -isnot [bool] -or $value) { throw "Repository $flag is set or unknown." }
        }
        if((Get-PreparationValue $record 'TechnicianProtected') -eq $true -or
                @(Get-PreparationValue $record 'ProtectedReasons') -contains 'TechnicianDefined') {
            throw 'The selected repository is technician-protected.'
        }
    }
    if([string](Get-PreparationValue $Disk 'BusType') -notin @('USB','SATA','ATA','NVMe','SAS','SCSI','RAID','SD','MMC','1394','File Backed Virtual') -or
            [string](Get-PreparationValue $Disk 'HealthStatus') -ne 'Healthy') {
        throw 'The repository requires known local backing storage and a healthy disk.'
    }
    $diskStatus=@(Get-PreparationValue $Disk 'OperationalStatus')
    $volumeStatus=@(Get-PreparationValue $Partition 'VolumeOperationalStatus')
    if($diskStatus.Count -eq 0 -or @($diskStatus | Where-Object { [string]$_ -notin @('Online','OK') }).Count -gt 0 -or
            $volumeStatus.Count -eq 0 -or @($volumeStatus | Where-Object { [string]$_ -ne 'OK' }).Count -gt 0 -or
            [string](Get-PreparationValue $Partition 'VolumeHealthStatus') -ne 'Healthy' -or
            [string](Get-PreparationValue $Partition 'FileSystem') -ne 'NTFS') {
        throw 'The repository requires a healthy writable NTFS volume with known online status.'
    }
    $encryption=Get-PreparationValue $Partition 'BitLockerAssessment'
    if([string](Get-PreparationValue $encryption 'Status') -ne 'NotEncrypted') {
        throw 'Encrypted or unknown repository encryption is unsupported in initial machine capture.'
    }
}

function Get-PreparationRepositoryBinding {
    param([object]$Inventory,[string]$SourceDiskStableId,[string]$RepositoryDiskStableId,
        [string]$RepositoryPartitionStableId,[Guid]$RepositoryId,[string]$RepositoryPath,[UInt64]$RequiredBytes)
    $source=Get-PreparationDisk $Inventory $SourceDiskStableId
    $disk=Get-PreparationDisk $Inventory $RepositoryDiskStableId
    if($source.DiskNumber -eq $disk.DiskNumber) { throw 'Machine source and repository must be on different disks.' }
    $partitions=@(Get-PreparationValue $Inventory 'Partitions')
    $matches=@($partitions | Where-Object { Test-PreparationIdentity (Get-PreparationValue $_ 'StableId') $RepositoryPartitionStableId })
    if($matches.Count -ne 1 -or (Get-PreparationValue $matches[0] 'DiskNumber') -ne $disk.DiskNumber) {
        throw 'The repository partition identity does not bind uniquely to the selected repository disk.'
    }
    $partition=$matches[0]
    Assert-PreparationRepositoryState $disk $partition
    $parentId=Get-PreparationValue $partition 'ParentDiskStableId'
    if($null -ne $parentId -and -not (Test-PreparationIdentity $parentId $RepositoryDiskStableId)) {
        throw 'Repository parent disk identity is inconsistent with discovery.'
    }
    $owners=New-Object 'System.Collections.Generic.List[object]'
    foreach($candidate in $partitions) {
        foreach($access in @(Get-PreparationValue $candidate 'AccessPaths')) {
            if([string]::IsNullOrWhiteSpace([string]$access)) { continue }
            if(-not [IO.Path]::IsPathRooted([string]$access)) { continue }
            $accessRoot=[IO.Path]::GetFullPath([string]$access).TrimEnd('\','/')
            $path=$RepositoryPath.TrimEnd('\','/')
            if($path -ieq $accessRoot -or $path.StartsWith($accessRoot+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase)) {
                $owners.Add([pscustomobject]@{Partition=$candidate;Root=$accessRoot})
            }
        }
    }
    $owners=@($owners | Sort-Object { $_.Root.Length } -Descending)
    if($owners.Count -eq 0) { throw 'The repository path has no discovered partition access-path binding.' }
    $best=@($owners | Where-Object { $_.Root.Length -eq $owners[0].Root.Length })
    if(@($best | Where-Object { -not (Test-PreparationIdentity $_.Partition.StableId $RepositoryPartitionStableId) }).Count -ne 0) {
        throw 'The repository path belongs to a different or ambiguous partition.'
    }
    $accessRoot=$owners[0].Root
    $cursor=$RepositoryPath
    while($cursor.TrimEnd('\','/') -ine $accessRoot) {
        $item=Get-Item -LiteralPath $cursor -Force -ErrorAction Stop
        if(-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'Repository ancestry must be directories without reparse redirects.'
        }
        $cursor=Split-Path -Parent $cursor
        if([string]::IsNullOrWhiteSpace($cursor)) { throw 'Repository ancestry escaped its discovered access root.' }
    }
    $marker=Join-Path $RepositoryPath 'repository.json'
    $markerItem=Get-Item -LiteralPath $marker -Force -ErrorAction Stop
    if($markerItem.PSIsContainer -or ($markerItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or $markerItem.Length -gt 64KB) {
        throw 'The repository marker must be a bounded regular file without reparse redirects.'
    }
    $markerHash=(Get-FileHash -LiteralPath $marker -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
    $repositories=@(Find-RecoveryImageRepository -SearchRoot $RepositoryPath)
    if($repositories.Count -ne 1 -or $repositories[0].State -ne 'Available' -or
            -not (Test-PreparationIdentity $repositories[0].RepositoryId $RepositoryId) -or
            [IO.Path]::GetFullPath($repositories[0].RepositoryPath).TrimEnd('\','/') -ine $RepositoryPath.TrimEnd('\','/') -or
            [IO.Path]::GetFullPath($repositories[0].MarkerPath) -ine $marker -or
            $repositories[0].PublicationMode -notin @('AtomicRename','CommitMarker')) {
        throw 'The exact selected repository marker is unavailable or its identity/path is inconsistent.'
    }
    if((Get-FileHash -LiteralPath $marker -Algorithm SHA256 -ErrorAction Stop).Hash -ine $markerHash) {
        throw 'The repository marker changed while it was inspected.'
    }
    [UInt64]$free=Get-PreparationBytes (Get-PreparationValue $partition 'SizeRemainingBytes') 'repository free space'
    [UInt64]$size=Get-PreparationBytes (Get-PreparationValue $partition 'SizeBytes') 'repository partition size'
    [UInt64]$offset=Get-PreparationBytes (Get-PreparationValue $partition 'OffsetBytes') 'repository partition offset'
    [UInt64]$diskSize=Get-PreparationBytes (Get-PreparationValue $disk 'SizeBytes') 'repository disk size'
    if($size -eq 0 -or ([decimal]$offset+$size) -gt $diskSize) { throw 'Repository partition geometry does not fit its disk.' }
    if($free -gt $size -or $free -lt $RequiredBytes) {
        throw "Insufficient or inconsistent repository capacity: need $RequiredBytes bytes; discovered $free bytes free."
    }
    $number=Get-PreparationValue $partition 'PartitionNumber'
    [int]$parsedNumber=0
    if($null -eq $number -or -not [int]::TryParse([string]$number,[ref]$parsedNumber) -or $parsedNumber -lt 1 -or @($partitions | Where-Object {
                (Get-PreparationValue $_ 'DiskNumber') -eq $disk.DiskNumber -and
                (Get-PreparationValue $_ 'PartitionNumber') -eq $number }).Count -ne 1) {
        throw 'Repository native partition-number binding is missing or ambiguous.'
    }
    return [pscustomobject][ordered]@{
        RepositoryId=$RepositoryId.ToString('D'); RepositoryPath=$RepositoryPath
        DiskStableId=[string]$disk.StableId; PartitionStableId=[string]$partition.StableId
        ObservedDiskNumber=$disk.DiskNumber; ObservedPartitionNumber=$number
        PartitionOffsetBytes=$offset
        PartitionSizeBytes=$size; AccessRoot=$accessRoot; PublicationMode=$repositories[0].PublicationMode
        MarkerSha256=$markerHash; AvailableBytes=$free
    }
}

function Assert-PreparationSourceLayoutBinding {
    param([object]$Assessment,[object]$Layout,[object]$Disk,[object]$Inventory)
    if($Layout.SchemaId -ne 'winpe-recovery.gpt-disk-layout' -or $Layout.SchemaVersion -ne '1.0' -or
            $Layout.AuthorizesMutation -isnot [bool] -or $Layout.AuthorizesMutation -or
            $Layout.ContentVerified -isnot [bool] -or $Layout.ContentVerified -or
            $Layout.NativeSource -ne 'IOCTL_DISK_GET_DRIVE_LAYOUT_EX' -or
            -not (Test-PreparationIdentity $Layout.DiskStableId $Assessment.SourceDiskStableId) -or
            -not (Test-PreparationIdentity $Layout.DiskGuid (Get-PreparationValue $Disk 'Guid')) -or
            $Layout.DiskSizeBytes -ne $Assessment.DiskSizeBytes -or $Layout.LogicalSectorSize -ne $Assessment.LogicalSectorSize -or
            $Layout.PhysicalSectorSize -ne $Assessment.PhysicalSectorSize -or
            @($Layout.Partitions).Count -ne @($Assessment.Partitions).Count -or
            $Layout.LayoutFingerprint -notmatch '^[0-9a-f]{64}$' -or
            (Get-PreparationFingerprint $Layout 'LayoutFingerprint') -cne $Layout.LayoutFingerprint) {
        throw 'Native GPT metadata does not bind the selected source assessment or its fingerprint.'
    }
    foreach($part in $Assessment.Partitions) {
        $matches=@($Layout.Partitions | Where-Object { Test-PreparationIdentity $_.PartitionStableId $part.PartitionStableId })
        $discovered=@($Inventory.Partitions | Where-Object { Test-PreparationIdentity $_.StableId $part.PartitionStableId })
        if($matches.Count -ne 1 -or $matches[0].OffsetBytes -ne $part.OffsetBytes -or $matches[0].SizeBytes -ne $part.SizeBytes -or
                -not (Test-PreparationIdentity $matches[0].GptType $part.GptType) -or
                $discovered.Count -ne 1 -or $matches[0].PartitionNumber -ne $discovered[0].PartitionNumber -or
                $matches[0].GptAttributes -notmatch '^0x[0-9a-f]{16}$') {
            throw 'Native GPT partition coverage, identities, geometry or attributes changed from source assessment.'
        }
    }
}

function Get-RecoveryMachineCapturePreparation {
    <# Read-only preparation. Creates no directories, images, operation plans,
       confirmation challenges or repository state. All identities are explicit. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$SourceDiskStableId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$WindowsPartitionStableId,
        [Parameter(Mandatory)][Guid]$RepositoryId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$RepositoryPath,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$RepositoryDiskStableId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$RepositoryPartitionStableId
    )
    if($RepositoryId -eq [Guid]::Empty -or (Test-PreparationIdentity $SourceDiskStableId $RepositoryDiskStableId)) {
        throw 'Select a nonempty repository UUID on a different explicitly selected disk.'
    }
    foreach($id in @($SourceDiskStableId,$WindowsPartitionStableId,$RepositoryDiskStableId,$RepositoryPartitionStableId)) {
        if($id -match '^\s|\s$|^[A-Za-z]:?[\\/]?$') { throw 'Use stable identities, not drive letters or whitespace.' }
    }
    if($RepositoryPartitionStableId -match '^\d+$' -or -not [IO.Path]::IsPathRooted($RepositoryPath) -or
            ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT -and $RepositoryPath -match '^[A-Za-z]:[^\\/]')) {
        throw 'Use an absolute repository path and a stable partition identity, not a partition number.'
    }
    $repositoryRoot=[IO.Path]::GetFullPath($RepositoryPath).TrimEnd('\','/')
    if((Split-Path -Leaf $repositoryRoot) -ine 'RecoveryImages') { throw 'Select the exact RecoveryImages repository directory, not its parent.' }
    $before=Get-RecoveryStorageInventory -IncludeProtectionAssessment
    $installations=@(Get-RecoveryWindowsInstallation -Inventory $before)
    $assessment=Get-RecoveryMachineCaptureAssessment -Inventory $before -WindowsInstallations $installations `
        -SourceDiskStableId $SourceDiskStableId -WindowsPartitionStableId $WindowsPartitionStableId
    if(-not $assessment.SourceLayoutSupported) { throw ('Machine source has blockers: '+(@($assessment.Blockers.Code) -join ', ')) }
    [decimal]$required=[decimal]$assessment.EstimatedCaptureBytes+1GB
    if($required -gt [UInt64]::MaxValue) { throw 'Aggregate machine capture capacity estimate overflow.' }
    $repository=Get-PreparationRepositoryBinding $before $SourceDiskStableId $RepositoryDiskStableId `
        $RepositoryPartitionStableId $RepositoryId $repositoryRoot ([UInt64]$required)
    foreach($part in $assessment.Partitions) {
        foreach($access in $part.AccessPaths) {
            $sourceRoot=[IO.Path]::GetFullPath([string]$access).TrimEnd('\','/')
            if($repositoryRoot -ieq $sourceRoot -or $repositoryRoot.StartsWith($sourceRoot+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase) -or
                    $sourceRoot.StartsWith($repositoryRoot+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase)) {
                throw 'Machine source paths and repository ancestry must be independent.'
            }
        }
    }
    $layout=Get-RecoveryGptDiskLayout -DiskStableId $SourceDiskStableId
    $after=Get-RecoveryStorageInventory -IncludeProtectionAssessment
    $freshInstallations=@(Get-RecoveryWindowsInstallation -Inventory $after)
    $freshAssessment=Get-RecoveryMachineCaptureAssessment -Inventory $after -WindowsInstallations $freshInstallations `
        -SourceDiskStableId $SourceDiskStableId -WindowsPartitionStableId $WindowsPartitionStableId
    if(-not $freshAssessment.SourceLayoutSupported -or
            (Get-PreparationFingerprint $assessment) -cne (Get-PreparationFingerprint $freshAssessment)) {
        throw 'Machine source assessment changed during preparation.'
    }
    $source=Get-PreparationDisk $before $SourceDiskStableId
    $freshSource=Get-PreparationDisk $after $SourceDiskStableId
    if($source.DiskNumber -ne $freshSource.DiskNumber -or
            -not (Test-PreparationIdentity (Get-PreparationValue $source 'Guid') (Get-PreparationValue $freshSource 'Guid'))) {
        throw 'Machine source disk number or GPT identity changed during preparation.'
    }
    Assert-PreparationSourceLayoutBinding $assessment $layout $source $before
    Assert-PreparationSourceLayoutBinding $freshAssessment $layout $freshSource $after
    $freshRepository=Get-PreparationRepositoryBinding $after $SourceDiskStableId $RepositoryDiskStableId `
        $RepositoryPartitionStableId $RepositoryId $repositoryRoot ([UInt64]$required)
    if((Get-PreparationFingerprint $repository 'AvailableBytes') -cne (Get-PreparationFingerprint $freshRepository 'AvailableBytes')) {
        throw 'Repository identity, geometry, path binding or marker changed during preparation.'
    }
    $selected=@($installations | Where-Object { Test-PreparationIdentity $_.PartitionStableId $WindowsPartitionStableId })
    $freshSelected=@($freshInstallations | Where-Object { Test-PreparationIdentity $_.PartitionStableId $WindowsPartitionStableId })
    if($selected.Count -ne 1 -or $freshSelected.Count -ne 1 -or $selected[0].RootPath -ine $freshSelected[0].RootPath) {
        throw 'Selected Windows installation path changed during preparation.'
    }
    $payloads=@(foreach($part in $freshAssessment.Partitions) {
        $native=@($layout.Partitions | Where-Object { Test-PreparationIdentity $_.PartitionStableId $part.PartitionStableId })[0]
        [pscustomobject][ordered]@{
            Order=$part.Order; PartitionStableId=$part.PartitionStableId; Role=$part.Role
            NativePartitionNumber=$native.PartitionNumber
            GptType=$native.GptType; OffsetBytes=$native.OffsetBytes; SizeBytes=$native.SizeBytes
            GptAttributes=$native.GptAttributes; Name=$native.Name; AccessPaths=@($part.AccessPaths)
            ContentAction=$part.ContentAction; EstimatedCaptureBytes=$part.EstimatedCaptureBytes
            ImageRelativePath=if($part.ContentAction -eq 'CapturePartitionContents') { 'images/partition-{0:d4}.wim' -f $part.Order } else { $null }
        }
    })
    $result=[pscustomobject][ordered]@{
        SchemaId='winpe-recovery.machine-capture-preparation'; SchemaVersion='1.0'
        Source=[pscustomobject][ordered]@{
            DiskStableId=$freshAssessment.SourceDiskStableId; DiskGuid=$layout.DiskGuid
            WindowsPartitionStableId=$WindowsPartitionStableId; WindowsRoot=$freshSelected[0].RootPath
            DiskSizeBytes=$freshAssessment.DiskSizeBytes; LogicalSectorSize=$freshAssessment.LogicalSectorSize
            PhysicalSectorSize=$freshAssessment.PhysicalSectorSize
            StartingUsableOffsetBytes=$layout.StartingUsableOffsetBytes; UsableLengthBytes=$layout.UsableLengthBytes
            MaximumPartitionCount=$layout.MaximumPartitionCount
            AssessmentFingerprint=Get-PreparationFingerprint $freshAssessment; LayoutFingerprint=$layout.LayoutFingerprint
        }
        Repository=$freshRepository
        Partitions=$payloads
        EstimatedPayloadBytes=[UInt64]$freshAssessment.EstimatedCaptureBytes
        ScratchAndMetadataAllowanceBytes=[UInt64]1GB; RequiredRepositoryBytes=[UInt64]$required
        PrerequisitesBound=$true; AuthorizesMutation=$false; ReadyForCapture=$false
        ExecutionSupported=$false; ContentVerified=$false
    }
    $fingerprint=Get-PreparationFingerprint $result
    Add-Member -InputObject $result -NotePropertyName PreparationFingerprint -NotePropertyValue $fingerprint
    return ($result | ConvertTo-Json -Depth 24 | ConvertFrom-Json)
}

Export-ModuleMember -Function Get-RecoveryMachineCapturePreparation
