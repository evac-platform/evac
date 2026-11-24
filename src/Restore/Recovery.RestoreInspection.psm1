#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$srcRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $srcRoot 'Repositories/Recovery.Repositories.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Core/Progress/Recovery.Progress.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Storage/Recovery.Storage.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Imaging/Engine/Recovery.Imaging.psd1') -ErrorAction Stop
. (Join-Path $PSScriptRoot 'VerificationAttempts.ps1')

function Assert-RecoveryRestorePlainPath {
    param([Parameter(Mandatory)][string]$Path)
    $current = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    while ($null -ne $current) {
        if (($current.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Restore source paths cannot traverse reparse points: $($current.FullName)"
        }
        if ($current -is [IO.FileInfo]) { $current = $current.Directory }
        else { $current = $current.Parent }
    }
}

function Get-RecoveryWindowsVolumeRestoreSource {
    <#
    .SYNOPSIS Read-only integrity assessment of one explicitly selected volume capture.
    .DESCRIPTION
    Reads and hashes source content only. Does not inspect native WIM contents,
    discover/select a target, create an execution plan or authorize restoration.
    Executors must independently revalidate source content and target identities.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][Guid]$RepositoryId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$RepositoryPath,
        [Parameter(Mandatory)][Guid]$ImageSetId,
        [Guid]$VerificationAttemptId=[Guid]::Empty
    )
    if ($RepositoryId -eq [Guid]::Empty -or $ImageSetId -eq [Guid]::Empty) {
        throw 'Explicit non-empty repository and Image Set identities are required.'
    }
    $repositoryRoot = [IO.Path]::GetFullPath($RepositoryPath)
    Assert-RecoveryRestorePlainPath -Path $repositoryRoot
    $catalog = Get-RecoveryImageCatalog -RepositoryPath $repositoryRoot
    if ([Guid]$catalog.RepositoryId -ne $RepositoryId -or
        -not [string]::Equals($catalog.RepositoryPath.TrimEnd('\','/'),
            $repositoryRoot.TrimEnd('\','/'), [StringComparison]::OrdinalIgnoreCase)) {
        throw 'The explicitly selected repository path and identity must match its marker.'
    }
    $selected = @($catalog.Entries | Where-Object { [string]$_.ImageSetId -ieq $ImageSetId.ToString() })
    if ($selected.Count -ne 1 -or $selected[0].State -ne 'Available') {
        throw 'The selected Image Set must be uniquely available and verified.'
    }
    if ($selected[0].CaptureType -ne 'WindowsVolumeCapture') {
        throw 'Volume recovery requires WindowsVolumeCapture; generalized deployment remains separate.'
    }
    $setRoot = Join-Path $repositoryRoot $ImageSetId.ToString()
    Assert-RecoveryRestorePlainPath -Path $setRoot
    $documents = [ordered]@{Repository=(Join-Path $repositoryRoot 'repository.json')}
    foreach ($name in @('manifest','metadata','checksums','layout')) {
        $documents[$name] = Join-Path $setRoot ($name + '.json')
    }
    $marker = Get-Content -LiteralPath $documents.Repository -Raw | ConvertFrom-Json
    if ($marker.PublicationMode -eq 'CommitMarker') {
        $documents.Committed = Join-Path $setRoot 'COMMITTED'
    }
    $before = [ordered]@{}
    foreach ($name in $documents.Keys) {
        Assert-RecoveryRestorePlainPath -Path $documents[$name]
        $before[$name] = Get-RecoveryFileSha256 -LiteralPath $documents[$name]
    }
    $manifest = Get-Content -LiteralPath $documents.manifest -Raw | ConvertFrom-Json
    $checksums = Get-Content -LiteralPath $documents.checksums -Raw | ConvertFrom-Json
    $layout = Get-Content -LiteralPath $documents.layout -Raw | ConvertFrom-Json
    $images = @($manifest.Images)
    $partitions = @($layout.Partitions)
    if ($manifest.CaptureType -ne 'WindowsVolumeCapture' -or
        $images.Count -ne 1 -or $images[0].Format -ne 'WIM' -or
        $images[0].ImageIndex -ne 1) {
        throw 'The initial restore source contract supports exactly one WIM at image index 1.'
    }
    [UInt64]$originalSize = 0
    if ($layout.LayoutKind -ne 'WindowsVolume' -or $partitions.Count -ne 1 -or
        $partitions[0].Role -ne 'Windows' -or $partitions[0].FileSystem -ne 'NTFS' -or
        -not [UInt64]::TryParse([string]$partitions[0].SizeBytes, [ref]$originalSize) -or
        $originalSize -eq 0) {
        throw 'Restore source requires one Windows NTFS volume with its original capacity recorded.'
    }
    $records = @($checksums.Files)
    if ($records.Count -ne 1 -or $records[0].Path -cne $images[0].Path) {
        throw 'Restore source requires one unambiguous image checksum record.'
    }
    $imagePath = [IO.Path]::GetFullPath((Join-Path $setRoot ([string]$images[0].Path)))
    if (-not $imagePath.StartsWith($setRoot.TrimEnd('\','/') + [IO.Path]::DirectorySeparatorChar,
            [StringComparison]::OrdinalIgnoreCase)) {
        throw 'The image path escapes the selected Image Set.'
    }
    Assert-RecoveryRestorePlainPath -Path $imagePath
    $imageFile = Get-Item -LiteralPath $imagePath
    if ([UInt64]$imageFile.Length -ne [UInt64]$images[0].SizeBytes -or
        [UInt64]$imageFile.Length -ne [UInt64]$records[0].SizeBytes) {
        throw 'Restore image sizes do not agree.'
    }
    $metadataKey=($before.Keys | ForEach-Object { [string]$_+':'+[string]$before[$_] }) -join '|'
    $sha256 = Get-RecoveryRestoreImageSha256 -ImagePath $imagePath -MetadataKey $metadataKey -VerificationAttemptId $VerificationAttemptId
    if ($sha256 -ine [string]$records[0].Sha256) { throw 'Restore source SHA-256 mismatch.' }
    foreach ($name in $documents.Keys) {
        Assert-RecoveryRestorePlainPath -Path $documents[$name]
        if ((Get-RecoveryFileSha256 -LiteralPath $documents[$name]) -cne $before[$name]) {
            throw 'Restore source metadata changed during inspection; inspect again.'
        }
    }
    $fresh = Get-RecoveryImageCatalog -RepositoryPath $repositoryRoot
    $available = @($fresh.Entries | Where-Object {
        [string]$_.ImageSetId -ieq $ImageSetId.ToString() -and $_.State -eq 'Available'
    })
    if ([Guid]$fresh.RepositoryId -ne $RepositoryId -or $available.Count -ne 1) {
        throw 'Restore source publication state changed during inspection.'
    }
    return [pscustomobject][ordered]@{
        SchemaId = 'winpe-recovery.volume-restore-source'
        SchemaVersion = '1.0'
        IsReadOnly = $true
        AuthorizesMutation = $false
        RepositoryId = $RepositoryId
        RepositoryPath = $repositoryRoot
        ImageSetId = $ImageSetId
        CaptureType = 'WindowsVolumeCapture'
        Scope = 'WindowsVolumeOnly'
        FriendlyName = $selected[0].FriendlyName
        ImagePath = $imagePath
        ImageIndex = 1
        StoredSizeBytes = [UInt64]$imageFile.Length
        Sha256 = $sha256
        IntegrityPassed = $true
        MetadataSha256 = [pscustomobject]$before
        OriginalWindowsVolumeSizeBytes = $originalSize
        NativeInspectionRequired = $true
        BootQualification = 'Pending'
        ExcludedPartitionRoles = @('EFI','MSR','WinRE')
    }
}

function Get-RecoveryVolumeRestoreRequirements {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$ImagePath,[Parameter(Mandatory)][string]$ProviderId,[Guid]$VerificationAttemptId=[Guid]::Empty)
    $entry=$null
    if ($script:restoreVerificationAttempts.ContainsKey($VerificationAttemptId.ToString())) {
        $entry=$script:restoreVerificationAttempts[$VerificationAttemptId.ToString()]
    }
    if ($null -ne $entry -and $null -ne $entry.Lease -and $entry.ImagePath -ieq $ImagePath -and
        $entry.ProviderId -ceq $ProviderId -and $null -ne $entry.Requirements -and $entry.Lease.IsCurrent()) {
        return [pscustomobject]@{NativeImageSizeBytes=[UInt64]$entry.Requirements.NativeImageSizeBytes;RequiredFreeBytes=[UInt64]$entry.Requirements.RequiredFreeBytes}
    }
    $inspection=Invoke-RecoveryImagingOperation -OperationType InspectWim -ProviderId $ProviderId -IsMutating $false -Parameters @{ImagePath=$ImagePath}
    if ($inspection.Status -ne 'Succeeded' -or -not $inspection.Data.MetadataAvailable) {
        throw 'Native WIM inspection failed; restore cannot be planned.'
    }
    $images=@($inspection.Data.Images)
    [UInt64]$expanded=0
    if ($images.Count -ne 1 -or $images[0].ImageIndex -ne 1 -or
        -not [UInt64]::TryParse([string]$images[0].ImageSizeBytes,[ref]$expanded) -or $expanded -eq 0) {
        throw 'Native WIM inspection must report one image and its expanded size.'
    }
    if ([string]$images[0].Architecture -notin @('9','amd64','x64')) { throw 'Initial volume restore supports AMD64 images only.' }
    # Both operands must be UInt64 before overload resolution: casting the
    # result still lets PowerShell pick Int32 Max and overflow on real images.
    $tenPercentBytes=[UInt64][Math]::Ceiling([double]$expanded*0.1)
    $margin=[Math]::Max([UInt64]1GB,$tenPercentBytes)
    if ($expanded -gt ([UInt64]::MaxValue-$margin)) { throw 'Expanded image size is invalid.' }
    if ($null -ne $entry -and $null -ne $entry.Lease -and $entry.ImagePath -ieq $ImagePath -and $entry.Lease.IsCurrent()) {
        $entry.Requirements=@{NativeImageSizeBytes=$expanded;RequiredFreeBytes=($expanded+$margin)}
        $entry.ProviderId=$ProviderId
    }
    [pscustomobject]@{NativeImageSizeBytes=$expanded;RequiredFreeBytes=($expanded+$margin)}
}

function Assert-RecoveryVolumeRestoreTarget {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Target,[Parameter(Mandatory)][object]$Source,[Parameter(Mandatory)][UInt64]$RequiredFreeBytes,[switch]$AllowAppliedTarget)
    $inventory=Get-RecoveryStorageInventory
    $disk=@($inventory.Disks | Where-Object { [string]$_.StableId -ieq [string]$Target.DiskStableId })
    $windows=@($inventory.Partitions | Where-Object { [string]$_.StableId -ieq [string]$Target.WindowsPartitionStableId })
    $efi=@($inventory.Partitions | Where-Object { [string]$_.StableId -ieq [string]$Target.SystemPartitionStableId })
    $repository=@($inventory.Partitions | Where-Object { [string]$_.StableId -ieq [string]$Source.RepositoryPartitionStableId })
    $repositoryDisk=@($inventory.Disks | Where-Object { [string]$_.StableId -ieq [string]$Source.RepositoryDiskStableId })
    if ($disk.Count -ne 1 -or $windows.Count -ne 1 -or $efi.Count -ne 1 -or $repository.Count -ne 1 -or $repositoryDisk.Count -ne 1) {
        throw 'Restore requires unique fresh disk and partition identities.'
    }
    if ($windows[0].DiskNumber -ne $disk[0].DiskNumber -or $efi[0].DiskNumber -ne $disk[0].DiskNumber -or
        $repository[0].DiskNumber -ne $repositoryDisk[0].DiskNumber -or
        [string]$disk[0].PartitionStyle -ne 'GPT' -or [UInt64]$disk[0].SizeBytes -ne [UInt64]$Target.DiskSizeBytes -or
        [UInt64]$windows[0].SizeBytes -ne [UInt64]$Target.WindowsPartitionSizeBytes -or
        [string]$windows[0].StableId -ieq [string]$efi[0].StableId -or
        [string]$repository[0].StableId -in @([string]$windows[0].StableId,[string]$efi[0].StableId)) {
        throw 'Restore target layout, capacity, or source separation does not match the selected identities.'
    }
    foreach($item in @($disk[0],$windows[0],$efi[0])) {
        foreach($flag in @('IsBoot','IsSystem','IsReadOnly','IsOffline')) {
            $p=$item.PSObject.Properties[$flag]
            if ($null -eq $p -or $p.Value -isnot [bool] -or $p.Value) { throw "Restore target safety state is unsafe or unknown: $flag" }
        }
        $protected=$item.PSObject.Properties['ProtectedReasons']
        $technician=$item.PSObject.Properties['TechnicianProtected']
        if (($null -eq $protected -and $null -eq $technician) -or
            ($null -ne $protected -and @($protected.Value) -contains 'TechnicianDefined') -or
            ($null -ne $technician -and $technician.Value -eq $true)) { throw 'Restore target technician protection is set or unknown.' }
        if ($item.AddressableForMutation -ne $true) { throw 'Restore target is not addressable for mutation.' }
    }
    if ($windows[0].PartitionRole -ne 'BasicData' -or $windows[0].FileSystem -ne 'NTFS' -or
        $efi[0].PartitionRole -ne 'EfiSystem' -or $efi[0].FileSystem -ne 'FAT32') {
        throw 'Restore requires a prepared NTFS basic-data Windows partition and FAT32 EFI system partition.'
    }
    foreach($pair in @(@{Root=$Target.WindowsRoot;Partition=$windows[0]},@{Root=$Target.SystemRoot;Partition=$efi[0]})) {
        $resolved=[IO.Path]::GetFullPath([string]$pair.Root).TrimEnd('\','/')
        Assert-RecoveryRestorePlainPath -Path $resolved
        $matches=@($pair.Partition.AccessPaths | Where-Object { [IO.Path]::GetFullPath([string]$_).TrimEnd('\','/') -ieq $resolved })
        if ($matches.Count -eq 0) { throw 'Restore target path is not attached to its selected stable partition.' }
    }
    if (-not $AllowAppliedTarget -and @(Get-ChildItem -LiteralPath $Target.WindowsRoot -Force).Count -ne 0) { throw 'Restore requires an empty prepared Windows target. Existing data will not be erased.' }
    if ($null -eq $windows[0].SizeRemainingBytes -or [UInt64]$windows[0].SizeRemainingBytes -lt $RequiredFreeBytes) {
        throw 'Restore target has insufficient free space for the expanded image plus margin.'
    }
    if ($null -eq $efi[0].SizeRemainingBytes -or [UInt64]$efi[0].SizeRemainingBytes -lt 32MB) { throw 'EFI partition requires at least 32 MiB free.' }
    foreach($item in @($repository[0],$repositoryDisk[0])) {
        foreach($flag in @('IsReadOnly','IsOffline')) {
            $p=$item.PSObject.Properties[$flag]
            if ($null -eq $p -or $p.Value -isnot [bool] -or $p.Value) { throw 'Repository volume cannot store restore diagnostics safely.' }
        }
        $protected=$item.PSObject.Properties['ProtectedReasons']
        if ($null -eq $protected -or @($protected.Value) -contains 'TechnicianDefined') { throw 'Repository technician protection is set or unknown.' }
    }
    if ($null -eq $repository[0].SizeRemainingBytes -or [UInt64]$repository[0].SizeRemainingBytes -lt 512MB) {
        throw 'Repository volume requires 512 MiB free for disk-backed restore scratch and diagnostics.'
    }
    $repoRoot=[IO.Path]::GetFullPath([string]$Source.RepositoryPath)
    $bound=@($repository[0].AccessPaths | Where-Object {
        $prefix=[IO.Path]::GetFullPath([string]$_).TrimEnd('\','/')+[IO.Path]::DirectorySeparatorChar
        $repoRoot.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)
    })
    if ($bound.Count -eq 0) { throw 'Repository path is not attached to its selected stable partition.' }
}

function Assert-RecoveryVolumeRestoreExecutionSource {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Plan)
    if ($Plan.OperationType -ne 'RestoreOfflineWindows' -or $Plan.Parameters.Source.CaptureType -ne 'WindowsVolumeCapture') {
        throw 'Restore execution requires a distinct Windows volume restore plan.'
    }
    $source=$Plan.Parameters.Source
    $attemptId=[Guid]::Empty
    if ($null -ne $Plan.Parameters.Restore.PSObject.Properties['VerificationAttemptId']) { $attemptId=[Guid]$Plan.Parameters.Restore.VerificationAttemptId }
    $fresh=Get-RecoveryWindowsVolumeRestoreSource -RepositoryId $source.RepositoryId -RepositoryPath $source.RepositoryPath -ImageSetId $source.ImageSetId -VerificationAttemptId $attemptId
    if ($fresh.ImagePath -ine $source.ImagePath -or $fresh.Sha256 -ine $source.Sha256 -or $fresh.StoredSizeBytes -ne $source.SizeBytes) {
        throw 'Restore source changed after review.'
    }
    $expected=$Plan.Parameters.Restore.MetadataSha256
    $properties=@($fresh.MetadataSha256.PSObject.Properties)
    if ($properties.Count -ne @($expected.PSObject.Properties).Count) { throw 'Restore metadata binding changed.' }
    foreach($p in $properties) {
        if ($null -eq $expected.PSObject.Properties[$p.Name] -or $expected.($p.Name) -cne $p.Value) { throw 'Restore metadata binding changed.' }
    }
    $requirements=Get-RecoveryVolumeRestoreRequirements -ImagePath $fresh.ImagePath -ProviderId $Plan.ProviderId -VerificationAttemptId $attemptId
    if ($requirements.NativeImageSizeBytes -ne $Plan.Parameters.Restore.NativeImageSizeBytes -or
        $requirements.RequiredFreeBytes -ne $Plan.Parameters.Restore.RequiredFreeBytes) { throw 'Native restore image requirements changed.' }
    Assert-RecoveryVolumeRestoreTarget -Target $Plan.Parameters.Target -Source $source -RequiredFreeBytes $requirements.RequiredFreeBytes
    $expectedWork=Join-Path (Join-Path (Split-Path -Parent $source.RepositoryPath) 'RecoveryRestore') $Plan.OperationId.ToString()
    if ([IO.Path]::GetFullPath($Plan.Parameters.Restore.WorkRoot) -ine [IO.Path]::GetFullPath($expectedWork) -or
        $Plan.PlannedMutations[0].DiagnosticRoot -ine $expectedWork -or (Test-Path -LiteralPath $expectedWork)) {
        throw 'Restore diagnostics path changed or already exists.'
    }
    $parent=Split-Path -Parent $expectedWork
    while(-not (Test-Path -LiteralPath $parent)) { $parent=Split-Path -Parent $parent }
    Assert-RecoveryRestorePlainPath -Path $parent
}

Export-ModuleMember -Function @('Get-RecoveryWindowsVolumeRestoreSource','Get-RecoveryVolumeRestoreRequirements','Assert-RecoveryVolumeRestoreTarget','Assert-RecoveryVolumeRestoreExecutionSource','Start-RecoveryRestoreVerificationAttempt','Stop-RecoveryRestoreVerificationAttempt')
