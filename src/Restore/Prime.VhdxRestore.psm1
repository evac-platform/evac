#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
foreach($module in @('Storage/Prime.Storage.psd1','Core/Operations/Prime.Core.psd1','Core/Confirmation/Prime.Confirmation.psd1','Core/Native/Prime.Native.psd1','Core/Progress/Prime.Progress.psd1')){
    Import-Module (Join-Path (Split-Path $PSScriptRoot -Parent) $module) -ErrorAction Stop
}
function Get-VhdxRestoreValue($Item,[string]$Name,$Default=$null){if($null -ne $Item -and $null -ne $Item.PSObject.Properties[$Name]){return $Item.$Name};return $Default}
function Initialize-VhdxRestoreNative {
    Initialize-PrimeNativeAssembly -Name 'VhdxRestore'
    Initialize-PrimeNativeAssembly -Name 'ImageReadLease'
}
function Assert-VhdxRestorePath([string]$Path){
    $full=[IO.Path]::GetFullPath($Path)
    if($full.StartsWith('\\') -or $Path -match '[*?]' -or $full.Substring([IO.Path]::GetPathRoot($full).Length) -match ':'){throw 'Select a local capture set without alternate streams or wildcard paths.'}
    $probe=$full
    while($probe){
        $item=Get-Item -LiteralPath $probe -Force -ErrorAction Stop
        if($item.Attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Compressed -bor [IO.FileAttributes]::Encrypted)){throw 'Capture paths must not use redirects, compression or EFS.'}
        if($item.Name -like '*.partial'){throw 'Unpublished partial captures cannot be restored.'}
        $parent=[IO.Path]::GetDirectoryName($probe);if($parent -eq $probe){break};$probe=$parent
    }
    return $full
}
function Get-VhdxRestoreOwner([string]$Path,$Inventory){
    $pathFull=Assert-VhdxRestorePath $Path
    $owners=@(@(foreach($partition in @($Inventory.Partitions)){foreach($access in @($partition.AccessPaths)){
        if(-not [string]::IsNullOrWhiteSpace([string]$access)){
            $prefix=([IO.Path]::GetFullPath([string]$access)).TrimEnd('\','/')
            if($pathFull -ieq $prefix -or $pathFull.StartsWith($prefix+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase)){
                [pscustomobject]@{Partition=$partition;Length=$prefix.Length}
            }
        }
    }}) | Sort-Object Length -Descending)
    if($owners.Count -eq 0){throw 'Capture storage is not bound to an inventoried local partition.'}
    $best=@($owners | Where-Object Length -eq $owners[0].Length)
    $ids=@($best.Partition.StableId | Select-Object -Unique)
    if($ids.Count -ne 1 -or [string]::IsNullOrWhiteSpace([string]$ids[0])){throw 'Capture storage ownership is ambiguous.'}
    $part=$best[0].Partition;$disks=@($Inventory.Disks | Where-Object {$_.StableId -eq $part.ParentDiskStableId -and $_.DiskNumber -eq $part.DiskNumber})
    if($disks.Count -ne 1 -or @($Inventory.Disks | Where-Object DiskNumber -eq $part.DiskNumber).Count -ne 1 -or @($Inventory.Disks | Where-Object StableId -eq $part.ParentDiskStableId).Count -ne 1 -or $part.FileSystem -ne 'NTFS' -or $disks[0].IsOffline -ne $false -or $disks[0].HealthStatus -ne 'Healthy'){throw 'Capture storage must be an available healthy local NTFS partition.'}
    [pscustomobject][ordered]@{Disk=(Get-VhdxRestoreHardware $disks[0]);PartitionStableId=[string]$part.StableId;OffsetBytes=[UInt64]$part.OffsetBytes;SizeBytes=[UInt64]$part.SizeBytes}
}
function Get-VhdxRestoreHardware($Disk){
    $result=[ordered]@{}
    foreach($name in @('StableId','DiskNumber','IdentityKind','UniqueId','SerialNumber','BusType','SizeBytes','LogicalSectorSize','PhysicalSectorSize')){$result[$name]=Get-VhdxRestoreValue $Disk $name}
    [pscustomobject]$result
}
function Get-VhdxRestoreUnsafeReason($Disk,$Partitions,[switch]$Offline){
    [int]$diskNumber=-1
    if(-not [int]::TryParse([string](Get-VhdxRestoreValue $Disk 'DiskNumber'),[ref]$diskNumber) -or $diskNumber -lt 0){return 'disk number is missing or invalid'}
    if((Get-VhdxRestoreValue $Disk 'LogicalSectorSize') -notin @(512,4096) -or (Get-VhdxRestoreValue $Disk 'PhysicalSectorSize') -notin @(512,4096) -or (Get-VhdxRestoreValue $Disk 'PartitionStyle') -notin @('GPT','MBR','RAW')){return 'geometry or partition style is unknown'}
    $identityKind=[string](Get-VhdxRestoreValue $Disk 'IdentityKind')
    if($identityKind -notin @('UniqueId','SerialNumber') -or [string]::IsNullOrWhiteSpace([string](Get-VhdxRestoreValue $Disk $identityKind))){return 'persistent hardware identity is missing'}
    foreach($flag in @('IsBoot','IsSystem','IsReadOnly')){if((Get-VhdxRestoreValue $Disk $flag) -isnot [bool] -or $Disk.$flag){return "$flag is set or unknown"}}
    if((Get-VhdxRestoreValue $Disk 'IsOffline') -isnot [bool] -or $Disk.IsOffline -ne [bool]$Offline){return 'unexpected or unknown offline state'}
    if((Get-VhdxRestoreValue $Disk 'IdentityKind') -notin @('UniqueId','SerialNumber') -or [string]::IsNullOrWhiteSpace([string](Get-VhdxRestoreValue $Disk 'StableId'))){return 'persistent hardware identity is unavailable'}
    if((Get-VhdxRestoreValue $Disk 'BusType') -notin @('SATA','ATA','SAS','SCSI','RAID','NVMe')){return 'USB, removable and unknown buses are protected'}
    if((Get-VhdxRestoreValue $Disk 'HealthStatus') -ne 'Healthy'){return 'disk health is unsafe or unknown'}
    if(-not $Offline -and (Get-VhdxRestoreValue $Disk 'AddressableForMutation') -ne $true){return 'disk cannot be addressed safely'}
    $states=@(Get-VhdxRestoreValue $Disk 'OperationalStatus' @())
    if($Offline -and ($states.Count -eq 0 -or @($states | Where-Object {$_ -notin @('Offline','Online','OK')}).Count)){return 'offline disk operational status is unsafe or unknown'}
    $allowedFlags=if($Offline){@('Offline','DiskOperationalStatusNotHealthy')}else{@()}
    if(@(Get-VhdxRestoreValue $Disk 'SafetyFlags' @() | Where-Object {$_ -notin $allowedFlags}).Count){return 'disk inventory contains safety flags'}
    if(@(Get-VhdxRestoreValue $Disk 'ProtectedReasons' @()) -contains 'TechnicianDefined'){return 'disk is technician-protected'}
    $states=@(Get-VhdxRestoreValue $Disk 'OperationalStatus' @())
    if(-not $Offline -and ($states.Count -eq 0 -or @($states | Where-Object {$_ -notin @('Online','OK')}).Count)){return 'disk operational status is unsafe or unknown'}
    $runtimeRoots=@($env:SystemDrive,[IO.Path]::GetPathRoot($PSScriptRoot)) | Where-Object {$_} | ForEach-Object {$_.TrimEnd('\','/')}
    foreach($partition in @($Partitions)){
        foreach($flag in @('IsBoot','IsSystem')){if((Get-VhdxRestoreValue $partition $flag) -isnot [bool] -or $partition.$flag){return 'a target partition is boot/system or unknown'}}
        if(@(Get-VhdxRestoreValue $partition 'ProtectedReasons' @()) -contains 'TechnicianDefined'){return 'a partition is technician-protected'}
        if((Get-VhdxRestoreValue $partition 'FileSystemLabel' '') -in @('Ventoy','VTOYEFI')){return 'recovery media is protected'}
        foreach($access in @(Get-VhdxRestoreValue $partition 'AccessPaths' @())){if($runtimeRoots -contains ([string]$access).TrimEnd('\','/')){return 'target holds the running recovery environment'}}
    }
    return ''
}
function Get-PrimeVhdxRestoreImages {
    [CmdletBinding()]
    param([object]$Inventory=(Get-PrimeStorageInventory))

    $roots = @(foreach ($partition in @($Inventory.Partitions)) {
        $partition.AccessPaths | Where-Object { $_ -match '^[A-Za-z]:\\$' }
    })
    $unsupportedAttributes = [IO.FileAttributes]::ReparsePoint -bor
        [IO.FileAttributes]::Compressed -bor [IO.FileAttributes]::Encrypted
    $found = @(foreach ($root in ($roots | Sort-Object -Unique)) {
        # This is the folder used by the Scout VHDX capture menu. Probe its
        # exact path, then only its immediate children; never walk the drive.
        $captureRoot = Get-Item -LiteralPath ($root + 'EvacVhdxCaptures') -Force -ErrorAction SilentlyContinue
        if ($null -eq $captureRoot -or -not $captureRoot.PSIsContainer -or
                ($captureRoot.Attributes -band $unsupportedAttributes)) { continue }
        foreach ($folder in @(Get-ChildItem -LiteralPath $captureRoot.FullName -Directory -ErrorAction SilentlyContinue)) {
            if ($folder.Name -like '*.partial' -or ($folder.Attributes -band $unsupportedAttributes)) { continue }
            $manifest = Get-Item -LiteralPath (Join-Path $folder.FullName 'capture-set.json') -Force -ErrorAction SilentlyContinue
            if ($null -eq $manifest -or $manifest.PSIsContainer -or
                    ($manifest.Attributes -band $unsupportedAttributes)) { continue }
            [pscustomobject]@{ CaptureSetPath = $folder.FullName; Name = $folder.Name }
        }
    })
    @($found | Sort-Object CaptureSetPath -Unique)
}

function Read-VhdxRestoreCapture([string]$CaptureSetPath,[string]$ImageFileName){
    $root=Assert-VhdxRestorePath $CaptureSetPath
    $path=Assert-VhdxRestorePath (Join-Path $root 'capture-set.json')
    if((Get-Item -LiteralPath $path).Length -gt 4MB){throw 'Capture manifest is too large.'}
    $manifest=Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
    if($manifest.SchemaId -notin @('evac.vhdx-capture-set','winpe-recovery.vhdx-capture-set') -or $manifest.SchemaVersion -ne '1.0' -or $manifest.Status -ne 'Verified' -or $manifest.ProviderId -ne 'microsoft.virtdisk' -or $manifest.CaptureType -notin @('OfflineWholeDiskVhdx','OfflineUsedSpaceVhdx') -or $manifest.SourceFlagsRestored -isnot [bool] -or $manifest.SourceFlagsRestored -ne $true -or $manifest.CleanShutdownAcknowledged -isnot [bool] -or $manifest.CleanShutdownAcknowledged -ne $true){throw 'Only published verified EVAC VHDX capture sets are supported.'}
    $disks=@($manifest.Disks)
    if($disks.Count -lt 1 -or $disks.Count -gt 32 -or @($disks.FileName | Select-Object -Unique).Count -ne $disks.Count){throw 'Capture file list is invalid or ambiguous.'}
    foreach($disk in $disks){
        if($disk.FileName -cnotmatch '^disk-[0-9]{3}\.vhdx$' -or $disk.Source.FileName -cne $disk.FileName -or $disk.FileSha256 -cnotmatch '^[a-f0-9]{64}$' -or $disk.Verification.Verified -isnot [bool] -or $disk.Verification.Verified -ne $true -or $disk.Verification.Method -notin @('FullLogicalByteComparisonAndSha256','PreservedBytesAndOmittedZerosComparisonAndSha256') -or $disk.Verification.ImageLogicalSha256 -cnotmatch '^[a-f0-9]{64}$' -or $disk.Verification.SourceLogicalSha256 -cne $disk.Verification.ImageLogicalSha256 -or [UInt64]$disk.Verification.VerifiedBytes -ne [UInt64]$disk.Source.SizeBytes -or $disk.Source.LogicalSectorSize -notin @(512,4096) -or $disk.Source.PartitionStyle -notin @('GPT','MBR') -or [UInt64]$disk.Source.SizeBytes -lt 3MB -or [UInt64]$disk.Source.SizeBytes -gt 64TB -or [UInt64]$disk.Source.SizeBytes % [UInt64]$disk.Source.LogicalSectorSize){throw 'Capture disk geometry or verification metadata is invalid.'}
    }
    foreach($disk in $disks){[void](Assert-VhdxRestorePath (Join-Path $root $disk.FileName))}
    $selected=@($disks | Where-Object FileName -CEQ $ImageFileName)
    if($selected.Count -ne 1){throw 'Select one file from the capture manifest.'}
    [pscustomobject]@{Root=$root;ManifestPath=$path;ManifestSha256=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant();Manifest=$manifest;Disk=$selected[0];ImagePath=(Assert-VhdxRestorePath (Join-Path $root $selected[0].FileName))}
}
function Get-VhdxRestoreImageInfo([string]$Path){
    Initialize-VhdxRestoreNative;$image=[Prime.VhdxRestore.Image]::new($Path)
    try{Get-VhdxRestoreOpenInfo $image}finally{$image.Dispose()}
}
function Get-VhdxRestoreOpenInfo($Image){[pscustomobject][ordered]@{SizeBytes=$Image.SizeBytes;LogicalSectorSize=$Image.LogicalSectorSize;PartitionStyle=$Image.PartitionStyle;DiskGuid=$Image.DiskGuid}}
function Get-PrimeVhdxRestoreTargets {
    [CmdletBinding()]param([Parameter(Mandatory)]$Image,[Parameter(Mandatory)]$Source,[object]$Inventory=(Get-PrimeStorageInventory),[int]$AttachedSourceDiskNumber=-1)
    $eligible=@();$excluded=@()
    foreach($disk in @($Inventory.Disks)){
        $parts=@($Inventory.Partitions | Where-Object DiskNumber -eq $disk.DiskNumber)
        $reason=Get-VhdxRestoreUnsafeReason $disk $parts
        if($disk.DiskNumber -eq $Source.Disk.DiskNumber -or $disk.StableId -eq $Source.Disk.StableId -or $disk.DiskNumber -eq $AttachedSourceDiskNumber){$reason='disk contains the source or is its read-only attachment'}
        elseif([UInt64]$disk.SizeBytes -ne [UInt64]$Image.SizeBytes){$reason='target capacity must exactly match the captured virtual disk; resizing is not supported'}
        elseif($disk.LogicalSectorSize -ne $Image.LogicalSectorSize){$reason='logical sector size differs from the captured disk'}
        elseif($Image.DiskGuid -and @($Inventory.Disks | Where-Object {$_.DiskNumber -ne $disk.DiskNumber -and $_.DiskNumber -ne $AttachedSourceDiskNumber -and ([string](Get-VhdxRestoreValue $_ 'Guid' '')).Trim('{}') -ieq $Image.DiskGuid}).Count){$reason='another connected disk has the captured GPT identity; disconnect that original or clone'}
        if($reason){$excluded += [pscustomobject]@{DiskNumber=$disk.DiskNumber;Reason=$reason}}
        else{$eligible += [pscustomobject]@{Disk=$disk;Partitions=$parts}}
    }
    [pscustomobject]@{Disks=$eligible;ExcludedDisks=$excluded}
}
function New-PrimeVhdxRestorePlan {
    [CmdletBinding()]param([Parameter(Mandatory)][string]$CaptureSetPath,[Parameter(Mandatory)][string]$ImageFileName,[Parameter(Mandatory)][string]$TargetDiskStableId,[Guid]$OperationId=[Guid]::NewGuid(),[object]$Inventory=(Get-PrimeStorageInventory))
    $capture=Read-VhdxRestoreCapture $CaptureSetPath $ImageFileName
    $source=Get-VhdxRestoreOwner $capture.Root $Inventory
    $info=Get-VhdxRestoreImageInfo $capture.ImagePath
    if([UInt64]$info.SizeBytes -ne [UInt64]$capture.Disk.Source.SizeBytes -or $info.LogicalSectorSize -ne $capture.Disk.Source.LogicalSectorSize -or $info.PartitionStyle -ne $capture.Disk.Source.PartitionStyle){throw 'Native VHDX geometry differs from the capture manifest.'}
    $targets=Get-PrimeVhdxRestoreTargets -Image $info -Source $source -Inventory $Inventory
    $selected=@($targets.Disks | Where-Object {$_.Disk.StableId -ceq $TargetDiskStableId})
    if([string]::IsNullOrWhiteSpace($TargetDiskStableId) -or $selected.Count -ne 1 -or @($Inventory.Disks | Where-Object StableId -eq $TargetDiskStableId).Count -ne 1 -or @($Inventory.Disks | Where-Object DiskNumber -eq $selected[0].Disk.DiskNumber).Count -ne 1){throw 'Select one unique eligible target disk by stable identity.'}
    $target=$selected[0]
    $parts=@($target.Partitions | Sort-Object PartitionNumber | ForEach-Object {[pscustomobject][ordered]@{StableId=$_.StableId;PartitionNumber=$_.PartitionNumber;OffsetBytes=$_.OffsetBytes;SizeBytes=$_.SizeBytes;GptType=(Get-VhdxRestoreValue $_ 'GptType' '');MbrType=(Get-VhdxRestoreValue $_ 'MbrType' '')}})
    $p=@{CaptureSetPath=$capture.Root;ImageFileName=$ImageFileName;ManifestSha256=$capture.ManifestSha256;FileSha256=$capture.Disk.FileSha256;LogicalSha256=$capture.Disk.Verification.ImageLogicalSha256;Source=$source;Image=$info;Target=(Get-VhdxRestoreHardware $target.Disk);TargetPartitions=$parts;RequiredConfirmation='Y';DestroysAllExistingData=$true;TargetRemainsOffline=$true}
    New-PrimeOperationPlan -OperationId $OperationId -OperationType 'restore.vhdx' -IsMutating $true -ProviderId 'microsoft.virtdisk' -Parameters $p -PlannedMutations @(
        [pscustomobject]@{Sequence=1;Action='OfflineTarget';Target=$TargetDiskStableId;Effect='Takes selected disk offline';Description='Take the explicitly selected destination offline; it remains offline after success, cancellation or failure.'}
        [pscustomobject]@{Sequence=2;Action='OverwriteLogicalDisk';Target=$TargetDiskStableId;Effect='Destroys all existing data';Description='Overwrite the entire destination with the captured logical disk, including zero-filled sparse regions; commit primary boot metadata last.'}
        [pscustomobject]@{Sequence=3;Action='VerifyLogicalDisk';Target=$TargetDiskStableId;Effect='Read-only';Description='Read the complete destination back and compare SHA-256 with the captured logical disk. Windows boot must be tested separately.'}
    ) -Warnings @('All destination partitions and data will be overwritten.','No resizing, automatic boot repair, generalization or automatic resume.','Restore every required disk of a multi-disk capture separately; one disk does not certify whole-machine recovery.')
}
# Mockable native and operating-system boundaries.
function Test-VhdxRestoreWinPE {Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT'}
function Open-VhdxRestoreLease([string]$Path){Initialize-VhdxRestoreNative;[Prime.Restore.ImageReadLease]::new($Path)}
function Open-VhdxRestoreImage([string]$Path){Initialize-VhdxRestoreNative;[Prime.VhdxRestore.Image]::new($Path)}
function Set-VhdxRestoreOffline($Target){Set-Disk -Number $Target.DiskNumber -IsOffline $true -ErrorAction Stop}
function Open-VhdxRestoreTarget($Target){[Prime.VhdxRestore.Device]::OpenTarget([int]$Target.DiskNumber,[long]$Target.SizeBytes,[int]$Target.LogicalSectorSize)}
function New-VhdxRestoreCopyJob {
    # Scout field-test preset; boot-prefix handling and full verification are unchanged.
    [Prime.VhdxRestore.CopyJob]::new(4,4)
}
function Assert-VhdxRestoreTarget($Expected,$Inventory,[switch]$Offline){
    $found=@($Inventory.Disks | Where-Object {$_.StableId -ceq $Expected.StableId -and $_.DiskNumber -eq $Expected.DiskNumber})
    if($found.Count -ne 1 -or @($Inventory.Disks | Where-Object DiskNumber -eq $Expected.DiskNumber).Count -ne 1){throw 'Target disk identity became missing or ambiguous.'}
    if((Get-VhdxRestoreHardware $found[0] | ConvertTo-Json -Compress) -cne ($Expected | ConvertTo-Json -Compress)){throw 'Target hardware or geometry changed.'}
    $reason=Get-VhdxRestoreUnsafeReason $found[0] @($Inventory.Partitions | Where-Object DiskNumber -eq $Expected.DiskNumber) -Offline:$Offline
    if($reason){throw ('Target is no longer safe: '+$reason)}
}
function Invoke-PrimeVhdxRestore {
    [CmdletBinding()]param([Parameter(Mandatory)]$Plan,[Parameter(Mandatory)]$Challenge,[Parameter(Mandatory)][Guid]$ConfirmedPlanId,[Parameter(Mandatory)][string]$ConfirmationText,[Threading.CancellationToken]$CancellationToken=[Threading.CancellationToken]::None)
    if($Plan.OperationType -ne 'restore.vhdx' -or $Plan.ProviderId -ne 'microsoft.virtdisk' -or $Plan.IsMutating -ne $true){throw 'Unsupported VHDX restore plan.'}
    [void](Test-PrimeOperationConfirmation -OperationPlan $Plan -Challenge $Challenge -ConfirmedPlanId $ConfirmedPlanId -ConfirmationText $ConfirmationText)
    if(-not (Test-VhdxRestoreWinPE)){throw 'Physical VHDX restoration requires WinPE.'}
    $p=$Plan.Parameters
    $fresh=New-PrimeVhdxRestorePlan -CaptureSetPath $p.CaptureSetPath -ImageFileName $p.ImageFileName -TargetDiskStableId $p.Target.StableId -OperationId $Plan.OperationId
    foreach($name in @('Parameters','PlannedMutations','Warnings')){if(($fresh.$name | ConvertTo-Json -Depth 24 -Compress) -cne ($Plan.$name | ConvertTo-Json -Depth 24 -Compress)){throw 'The source, target or reviewed restore plan changed. Nothing was written.'}}
    $manifestLease=$null;$imageLease=$null;$image=$null;$target=$null;$job=$null;$evidence=$null;$started=$false;$offline=$false
    $journalPath=Join-Path $p.CaptureSetPath ('restore-'+$Plan.OperationId.ToString()+'.jsonl')
    $clock=[Diagnostics.Stopwatch]::StartNew()
    try{
        $manifestPath=Join-Path $p.CaptureSetPath 'capture-set.json';$imagePath=Join-Path $p.CaptureSetPath $p.ImageFileName
        $manifestLease=Open-VhdxRestoreLease $manifestPath;$imageLease=Open-VhdxRestoreLease $imagePath
        if((Get-FileHash -LiteralPath $manifestPath -Algorithm SHA256).Hash -ine $p.ManifestSha256){throw 'Capture manifest changed during custody acquisition.'}
        $CancellationToken.ThrowIfCancellationRequested()
        Write-Progress -Id 74 -Activity 'Restore VHDX to disk' -Status 'Verifying held source file' -PercentComplete -1
        if((Get-PrimeFileSha256 -LiteralPath $imagePath -NoActivity) -ine $p.FileSha256){throw 'VHDX file digest mismatch; no disk was changed.'}
        $image=Open-VhdxRestoreImage $imagePath
        if((Get-VhdxRestoreOpenInfo $image | ConvertTo-Json -Compress) -cne ($p.Image | ConvertTo-Json -Compress)){throw 'Opened source metadata changed.'}
        $inventory=Get-PrimeStorageInventory
        if((Get-VhdxRestoreOwner $p.CaptureSetPath $inventory | ConvertTo-Json -Depth 8 -Compress) -cne ($p.Source | ConvertTo-Json -Depth 8 -Compress)){throw 'Capture storage identity changed.'}
        $targets=Get-PrimeVhdxRestoreTargets -Image $p.Image -Source $p.Source -Inventory $inventory -AttachedSourceDiskNumber $image.DiskNumber
        if(@($targets.Disks | Where-Object {$_.Disk.StableId -ceq $p.Target.StableId}).Count -ne 1){throw 'Target became ineligible before taking it offline.'}
        Assert-VhdxRestoreTarget $p.Target $inventory
        if(-not $manifestLease.IsCurrent() -or -not $imageLease.IsCurrent()){throw 'Source file custody was lost.'}
        $CancellationToken.ThrowIfCancellationRequested()
        $evidence=[IO.StreamWriter]::new([IO.File]::Open($journalPath,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::Read));$evidence.AutoFlush=$true
        $evidence.WriteLine((@{OperationId=$Plan.OperationId;Stage='Reviewed';Target=$p.Target;Image=$p.ImageFileName;ManifestSha256=$p.ManifestSha256;TimestampUtc=[DateTime]::UtcNow.ToString('o')} | ConvertTo-Json -Depth 8 -Compress))
        $offline=$true;Set-VhdxRestoreOffline $p.Target
        Assert-VhdxRestoreTarget $p.Target (Get-PrimeStorageInventory) -Offline
        $target=Open-VhdxRestoreTarget $p.Target
        $inventory=Get-PrimeStorageInventory
        Assert-VhdxRestoreTarget $p.Target $inventory -Offline
        if((Get-VhdxRestoreOwner $p.CaptureSetPath $inventory | ConvertTo-Json -Depth 8 -Compress) -cne ($p.Source | ConvertTo-Json -Depth 8 -Compress) -or -not $manifestLease.IsCurrent() -or -not $imageLease.IsCurrent()){throw 'Source identity or custody changed immediately before write.'}
        $CancellationToken.ThrowIfCancellationRequested()
        $evidence.WriteLine('{"Stage":"WriteStarted","TargetRemainsOffline":true}')
        $job=New-VhdxRestoreCopyJob;$started=$true;$job.Start($image.Data,$target,[long]$p.Image.SizeBytes,$p.LogicalSha256)
        $lastStage='';$lastRecord=-5
        while(-not $job.Complete){
            $CancellationToken.ThrowIfCancellationRequested()
            # Pin floating-point overloads: an Int32 first argument can narrow
            # the Int64 disk capacity on Windows PowerShell 5.1.
            $percent=[int][Math]::Min(100.0,100.0*$job.CompletedBytes/[Math]::Max(1.0,[double]$job.TotalBytes))
            Write-Progress -Id 74 -Activity 'Restore VHDX to disk' -Status ($job.Stage+' | elapsed '+$clock.Elapsed.ToString('hh\:mm\:ss')) -PercentComplete $percent
            if($job.Stage -ne $lastStage -or $clock.Elapsed.TotalSeconds - $lastRecord -ge 5){$evidence.WriteLine((@{Stage=$job.Stage;CompletedBytes=$job.CompletedBytes;TotalBytes=$job.TotalBytes;TimestampUtc=[DateTime]::UtcNow.ToString('o')} | ConvertTo-Json -Compress));$lastStage=$job.Stage;$lastRecord=$clock.Elapsed.TotalSeconds}
            Start-Sleep -Milliseconds 100
        }
        $job.CheckResult()
        if($job.VerifiedSha256 -cne $p.LogicalSha256 -or -not $manifestLease.IsCurrent() -or -not $imageLease.IsCurrent()){throw 'Final source custody or logical verification failed.'}
        $evidence.WriteLine((@{Stage='Verified';Sha256=$job.VerifiedSha256;TargetRemainsOffline=$true;BootTested=$false} | ConvertTo-Json -Compress))
        [pscustomobject]@{Verified=$true;Target=$p.Target;VerifiedBytes=$p.Image.SizeBytes;LogicalSha256=$job.VerifiedSha256;TargetRemainsOffline=$true;BootTested=$false;JournalPath=$journalPath}
    }catch{
        if($evidence){try{$evidence.WriteLine((@{Stage='Failed';Error=$_.Exception.Message;TargetMutationStarted=$started;TargetMayBeOffline=$offline} | ConvertTo-Json -Compress))}catch{}}
        $errorObject=[InvalidOperationException]::new(('VHDX restore stopped. Destination may be incomplete and remains offline if it was taken offline. '+$_.Exception.Message),$_.Exception)
        $errorObject.Data['TargetMutationStarted']=$started;$errorObject.Data['TargetMayBeOffline']=$offline;$errorObject.Data['JournalPath']=$journalPath;throw $errorObject
    }finally{
        foreach($resource in @($job,$target,$image,$imageLease,$manifestLease,$evidence)){if($resource){try{$resource.Dispose()}catch{Write-Warning ('Restore resource cleanup failed: '+$_.Exception.Message)}}}
        Write-Progress -Id 74 -Activity 'Restore VHDX to disk' -Completed
    }
}
Export-ModuleMember -Function Get-PrimeVhdxRestoreImages,Get-PrimeVhdxRestoreTargets,New-PrimeVhdxRestorePlan,Invoke-PrimeVhdxRestore
function Get-PrimeVhdxRestoreSources {
    [CmdletBinding()]param([Parameter(Mandatory)][string]$CaptureSetPath)
    $root=Assert-VhdxRestorePath $CaptureSetPath
    $manifestPath=Assert-VhdxRestorePath (Join-Path $root 'capture-set.json')
    if((Get-Item -LiteralPath $manifestPath).Length -gt 4MB){throw 'Capture manifest is too large.'}
    $manifest=Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
    $disks=@($manifest.Disks);if($disks.Count -lt 1 -or $disks.Count -gt 32){throw 'Capture disk count is unsupported.'}
    foreach($disk in $disks){$capture=Read-VhdxRestoreCapture $root ([string]$disk.FileName);[pscustomobject]@{FileName=$capture.Disk.FileName;SizeBytes=$capture.Disk.Source.SizeBytes;PartitionStyle=$capture.Disk.Source.PartitionStyle;LogicalSectorSize=$capture.Disk.Source.LogicalSectorSize;CaptureName=$capture.Manifest.Name}}
}
function Get-PrimeVhdxRestoreAssessment {
    [CmdletBinding()]param([Parameter(Mandatory)][string]$CaptureSetPath,[Parameter(Mandatory)][string]$ImageFileName,[object]$Inventory=(Get-PrimeStorageInventory))
    $capture=Read-VhdxRestoreCapture $CaptureSetPath $ImageFileName
    $source=Get-VhdxRestoreOwner $capture.Root $inventory;$info=Get-VhdxRestoreImageInfo $capture.ImagePath
    if([UInt64]$info.SizeBytes -ne [UInt64]$capture.Disk.Source.SizeBytes -or $info.LogicalSectorSize -ne $capture.Disk.Source.LogicalSectorSize -or $info.PartitionStyle -ne $capture.Disk.Source.PartitionStyle){throw 'Native VHDX geometry differs from the capture manifest.'}
    $targets=Get-PrimeVhdxRestoreTargets -Image $info -Source $source -Inventory $inventory
    [pscustomobject]@{Image=$info;Source=$source;Disks=$targets.Disks;ExcludedDisks=$targets.ExcludedDisks}
}
Export-ModuleMember -Function Get-PrimeVhdxRestoreSources,Get-PrimeVhdxRestoreAssessment
