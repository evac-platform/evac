function Format-RecoveryTuiRestoreSize {
    param ([AllowNull()][object]$Bytes)
    if ($null -eq $Bytes) { return '?' }
    $value = [double]$Bytes
    if ($value -ge 1GB) { return ('{0:N1} GiB' -f ($value / 1GB)) }
    return ('{0:N0} MiB' -f ($value / 1MB))
}

function Get-RecoveryTuiCommandFailureText {
    param ([AllowNull()][object]$Result)
    $messages = @(@(Get-RecoveryTuiPropertyValue $Result 'Errors' @()) | ForEach-Object {
            ([string]$_.Message + ' ' + [string](Get-RecoveryTuiPropertyValue $_ 'TechnicalDetails' '')).Trim()
        })
    if ($messages.Count -eq 0) { return 'No further detail was reported.' }
    return ($messages -join '; ')
}

function Assert-RecoveryTuiOverwriteSourceCurrent {
    param([object]$State,[object]$Catalog,[object]$Image,[object]$Inspect)
    $fresh=Recovery.Commands\Invoke-RecoveryCommand -Name restore.inspect -Context $State.PlatformContext -Parameters @{
        RepositoryId=$Catalog.Data.RepositoryId;RepositoryPath=$Catalog.Data.RepositoryPath
        ImageSetId=$Image.ImageSetId;ProviderId='microsoft.dism'
        VerificationAttemptId=[Guid](Get-RecoveryTuiPropertyValue $State 'RestoreVerificationAttemptId' ([Guid]::Empty))
    }
    if ($fresh.Status -ne 'Succeeded') { throw ('Image recheck failed before erasing anything: '+(Get-RecoveryTuiCommandFailureText $fresh)) }
    # Reuse hash custody, not stale metadata or a different reviewed image.
    $before=$Inspect.Data | ConvertTo-Json -Depth 24 -Compress
    $after=$fresh.Data | ConvertTo-Json -Depth 24 -Compress
    if ($before -cne $after) { throw 'The image or its metadata changed after review; nothing was erased. Select the image again.' }
}

function Select-RecoveryTuiRestoreMode {
    <#
    .SYNOPSIS
    Asks how the restore target should be prepared. Blank selects the option
    that erases nothing.
    #>
    Write-Host ''
    Write-Host 'How should the restore target be prepared?'
    Write-Host '1. Use an existing EMPTY Windows partition (nothing is erased)'
    Write-Host '2. Replace a Windows partition: format it, then restore (its files are erased)'
    Write-Host '3. Wipe a whole disk: rebuild EFI/MSR/Windows, then restore (EVERYTHING on that disk is erased)'
    $choice = ([string](Read-Host 'Option [1], 2 or 3; Q cancels')).Trim()
    if ($choice -in @('', '1')) { return 'Existing' }
    if ($choice -eq '2') { return 'Reformat' }
    if ($choice -eq '3') { return 'Wipe' }
    if ($choice -ieq 'q') { throw [OperationCanceledException]::new('Restore was cancelled. Nothing was changed.') }
    throw 'Select option 1, 2 or 3, or Q to cancel.'
}

function New-RecoveryTuiRestoreSimulation {
    <#
    .SYNOPSIS
    Plans the restore of one image into an already prepared empty Windows
    partition and EFI partition. Shared by all three preparation options.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [Parameter(Mandatory)][object]$Catalog,
        [Parameter(Mandatory)][object]$Image,
        [Parameter(Mandatory)][object]$Repo,
        [Parameter(Mandatory)][object]$RepoDisk,
        [Parameter(Mandatory)][object]$Disk,
        [Parameter(Mandatory)][object]$WindowsPartition,
        [Parameter(Mandatory)][string]$WindowsRoot,
        [Parameter(Mandatory)][object]$EfiPartition,
        [Parameter(Mandatory)][string]$EfiRoot
    )
    $layout = [pscustomobject]@{
        DiskStableId = $Disk.StableId; PartitionStyle = 'GPT'; BootMode = 'UEFI'
        Partitions = @(
            [pscustomobject]@{ Role = 'Windows'; PartitionStableId = $WindowsPartition.StableId }
            [pscustomobject]@{ Role = 'System'; PartitionStableId = $EfiPartition.StableId }
        )
    }
    $planned = Recovery.Commands\Invoke-RecoveryCommand -Name restore.simulate -Context $State.PlatformContext -Parameters @{
        RepositoryId = $Catalog.Data.RepositoryId; RepositoryPath = $Catalog.Data.RepositoryPath
        RepositoryDiskStableId = $RepoDisk.StableId; RepositoryPartitionStableId = $Repo.StableId
        ImageSetId = $Image.ImageSetId; ImageIndex = 1; ProviderId = 'microsoft.dism'
        VerificationAttemptId = [Guid](Get-RecoveryTuiPropertyValue $State 'RestoreVerificationAttemptId' ([Guid]::Empty))
        TargetDiskStableId = $Disk.StableId; TargetDiskSizeBytes = [UInt64]$Disk.SizeBytes
        TargetWindowsPartitionStableId = $WindowsPartition.StableId; TargetWindowsRoot = $WindowsRoot
        TargetWindowsPartitionSizeBytes = [UInt64]$WindowsPartition.SizeBytes
        TargetSystemPartitionStableId = $EfiPartition.StableId; TargetSystemRoot = $EfiRoot
        TargetLayoutSnapshot = $layout
    }
    if ($planned.Status -ne 'Succeeded') { throw (Get-RecoveryTuiCommandFailureText $planned) }
    return $planned.Data
}

function Write-RecoveryTuiNotOffered {
    param ([AllowNull()][object[]]$Items, [scriptblock]$Format, [int]$Limit = 4)
    $rows = @($Items | Where-Object { $null -ne $_ })
    if ($rows.Count -eq 0) { return }
    Write-Host 'Not offered:'
    foreach ($row in @($rows | Select-Object -First $Limit)) { Write-Host ('  ' + (& $Format $row)) }
    if ($rows.Count -gt $Limit) { Write-Host ('  ...and {0} more.' -f ($rows.Count - $Limit)) }
}

function Get-RecoveryTuiPreparedTarget {
    <#
    .SYNOPSIS
    After the target was prepared, finds the Windows and EFI partitions by
    stable identity in a fresh inventory and makes sure both have one drive
    letter, so Restore can be planned.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [Parameter(Mandatory)][string]$DiskStableId,
        [string]$WindowsPartitionStableId,
        [string]$EfiPartitionStableId
    )
    $fresh = Recovery.Commands\Invoke-RecoveryCommand -Name storage.inventory -Context $State.PlatformContext
    if ($fresh.Status -ne 'Succeeded') { throw 'Fresh storage inventory failed after preparing the target.' }
    $disks = @($fresh.Data.Disks | Where-Object { [string]$_.StableId -ieq $DiskStableId })
    if ($disks.Count -ne 1) { throw 'The prepared disk is absent or ambiguous in a fresh inventory.' }
    $own = @($fresh.Data.Partitions | Where-Object { $_.DiskNumber -eq $disks[0].DiskNumber })
    # Wrap the whole expression: a one-element result from an if-expression is
    # unrolled to a scalar, and Windows PowerShell 5.1 under strict mode then has
    # no .Count on it.
    $windows = @(if ($WindowsPartitionStableId) {
            $own | Where-Object { [string]$_.StableId -ieq $WindowsPartitionStableId }
        }
        else { $own | Where-Object { $_.PartitionRole -eq 'BasicData' -and $_.FileSystem -eq 'NTFS' } })
    $efi = @(if ($EfiPartitionStableId) {
            $own | Where-Object { [string]$_.StableId -ieq $EfiPartitionStableId }
        }
        else { $own | Where-Object { $_.PartitionRole -eq 'EfiSystem' -and $_.FileSystem -eq 'FAT32' } })
    if ($windows.Count -ne 1 -or $efi.Count -ne 1) {
        throw 'Exactly one NTFS Windows partition and one FAT32 EFI partition are required on the prepared disk.'
    }
    $roots = Recovery.Commands\Invoke-RecoveryCommand -Name restore.target.access-paths -Context $State.PlatformContext -Parameters @{
        DiskStableId = $DiskStableId; WindowsPartitionStableId = $windows[0].StableId; SystemPartitionStableId = $efi[0].StableId
    }
    if ($roots.Status -ne 'Succeeded') { throw (Get-RecoveryTuiCommandFailureText $roots) }
    $again = Recovery.Commands\Invoke-RecoveryCommand -Name storage.inventory -Context $State.PlatformContext
    if ($again.Status -ne 'Succeeded') { throw 'Fresh storage inventory failed after assigning drive letters.' }
    $windowsFresh = @($again.Data.Partitions | Where-Object { [string]$_.StableId -ieq [string]$windows[0].StableId })
    $efiFresh = @($again.Data.Partitions | Where-Object { [string]$_.StableId -ieq [string]$efi[0].StableId })
    $diskFresh = @($again.Data.Disks | Where-Object { [string]$_.StableId -ieq $DiskStableId })
    if ($windowsFresh.Count -ne 1 -or $efiFresh.Count -ne 1 -or $diskFresh.Count -ne 1) {
        throw 'A prepared partition is absent or ambiguous after drive letters were assigned.'
    }
    return [pscustomobject]@{
        Disk = $diskFresh[0]; Windows = $windowsFresh[0]; WindowsRoot = [string]$roots.Data.WindowsRoot
        Efi = $efiFresh[0]; EfiRoot = [string]$roots.Data.SystemRoot
    }
}

function New-RecoveryTuiEfiPlan {
    param([object]$State,[object]$Image,[object]$Repo,[object]$RepoDisk,[object]$Target,[object]$Inspect,[switch]$WindowsWillBeFormatted)
    $result=Recovery.Commands\Invoke-RecoveryCommand -Name restore.efi.simulate -Context $State.PlatformContext -Parameters @{
        TargetDiskStableId=$Target.Disk.StableId;TargetWindowsPartitionStableId=$Target.Partition.StableId;WindowsRoot=$Target.Root
        RepositoryDiskStableId=$RepoDisk.StableId;RepositoryPartitionStableId=$Repo.StableId
        RequiredWindowsBytes=[UInt64]$Inspect.Data.Requirements.RequiredFreeBytes;ImageSetId=$Image.ImageSetId;WindowsWillBeFormatted=[bool]$WindowsWillBeFormatted
    }
    if ($result.Status -ne 'Succeeded') { throw ('The missing EFI partition cannot be prepared safely: '+(Get-RecoveryTuiCommandFailureText $result)) }
    return $result.Data
}

function Get-RecoveryTuiEfiReviewLines {
    param([object]$Plan)
    $lines=@('The EFI partition is missing. Create a new 260 MiB FAT32 EFI partition and assign its drive letter automatically.')
    foreach ($mutation in @($Plan.PlannedMutations)) {
        if ($mutation.Action -eq 'ShrinkEmptyWindowsPartition') { $lines+=('Shrink the selected Windows partition to {0}; no other partition is resized.' -f (Format-RecoveryTuiRestoreSize $mutation.SizeBytes)) }
    }
    $lines+=('EFI location: offset {0:N0} MiB on the selected disk. Existing partitions are not formatted to create EFI.' -f ($Plan.Parameters.Target.EfiOffsetBytes/1MB))
    return $lines
}

function Invoke-RecoveryTuiEfiPlanExecution {
    param([object]$State,[object]$Plan)
    $confirm=Recovery.Commands\Invoke-RecoveryCommand -Name operation.confirmation -Context $State.PlatformContext -Parameters @{Plan=$Plan}
    if ($confirm.Status -ne 'Succeeded') { throw 'EFI preparation confirmation could not be bound to the reviewed plan.' }
    $result=Recovery.Commands\Invoke-RecoveryCommand -Name restore.efi.execute -Context $State.PlatformContext -Parameters @{
        Plan=$Plan;Challenge=$confirm.Data;ConfirmedPlanId=$Plan.OperationId;ConfirmationText=$confirm.Data.RequiredPhrase
    }
    if ($result.Status -ne 'Succeeded') { throw (Get-RecoveryTuiCommandFailureText $result) }
    return $result.Data.EfiStableId
}

function Invoke-RecoveryTuiMissingEfiRestore {
    param([object]$State,[object]$Catalog,[object]$Image,[object]$Repo,[object]$RepoDisk,[object]$Target)
    $inspect=Recovery.Commands\Invoke-RecoveryCommand -Name restore.inspect -Context $State.PlatformContext -Parameters @{
        RepositoryId=$Catalog.Data.RepositoryId;RepositoryPath=$Catalog.Data.RepositoryPath;ImageSetId=$Image.ImageSetId;ProviderId='microsoft.dism'
        VerificationAttemptId=[Guid](Get-RecoveryTuiPropertyValue $State 'RestoreVerificationAttemptId' ([Guid]::Empty))
    }
    if ($inspect.Status -ne 'Succeeded') { throw ('Image validation failed before EFI creation: '+(Get-RecoveryTuiCommandFailureText $inspect)) }
    $efiPlan=New-RecoveryTuiEfiPlan -State $State -Image $Image -Repo $Repo -RepoDisk $RepoDisk -Target $Target -Inspect $inspect
    $lines=@(('Selected target: Disk {0}, Windows partition {1}, {2}.' -f $Target.Disk.DiskNumber,$Target.Partition.PartitionNumber,$Target.Root))
    $lines+=@(Get-RecoveryTuiEfiReviewLines -Plan $efiPlan)
    Write-RecoveryTuiOverwriteReview -Heading 'PREPARE EFI AND RESTORE - review' -Image $Image -Inspect $inspect -Catalog $Catalog -TargetLines $lines
    if (([string](Read-Host 'Prepare EFI and restore this Windows partition? [y/N]')).Trim() -notin @('y','yes')) { throw [OperationCanceledException]::new('Restore was cancelled. No partition was created or changed.') }
    Assert-RecoveryTuiOverwriteSourceCurrent -State $State -Catalog $Catalog -Image $Image -Inspect $inspect
    $efiId=Invoke-RecoveryTuiEfiPlanExecution -State $State -Plan $efiPlan
    $prepared=Get-RecoveryTuiPreparedTarget -State $State -DiskStableId $Target.Disk.StableId -WindowsPartitionStableId $Target.Partition.StableId -EfiPartitionStableId $efiId
    $plan=New-RecoveryTuiRestoreSimulation -State $State -Catalog $Catalog -Image $Image -Repo $Repo -RepoDisk $RepoDisk `
        -Disk $prepared.Disk -WindowsPartition $prepared.Windows -WindowsRoot $prepared.WindowsRoot -EfiPartition $prepared.Efi -EfiRoot $prepared.EfiRoot
    return Invoke-RecoveryTuiConfirmedRestore -State $State -Plan $plan -PreApproved
}

function Write-RecoveryTuiOverwriteReview {
    param (
        [Parameter(Mandatory)][string]$Heading,
        [Parameter(Mandatory)][object]$Image,
        [Parameter(Mandatory)][object]$Inspect,
        [Parameter(Mandatory)][object]$Catalog,
        [Parameter(Mandatory)][AllowEmptyString()][string[]]$TargetLines
    )
    Write-Host ''
    Write-Host $Heading -ForegroundColor Yellow
    Write-Host ('Image: {0} ({1})' -f $Image.FriendlyName, $Image.ImageSetId)
    Write-Host ('  Verified now: SHA-256 {0}; about {1} when restored' -f $Inspect.Data.Source.Sha256,
        (Format-RecoveryTuiRestoreSize $Inspect.Data.Requirements.NativeImageSizeBytes))
    Write-Host ('Repository: {0} - not changed' -f $Catalog.Data.RepositoryPath)
    foreach ($line in $TargetLines) { Write-Host $line }
    Write-Host 'Then the image is applied, boot files are created, evidence is written and the result is verified.'
    Write-Host 'Disk identities are checked before changes; the source image is preserved.'
}

function Invoke-RecoveryTuiWipeRestore {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State, [Parameter(Mandatory)][object]$Catalog, [Parameter(Mandatory)][object]$Image,
        [Parameter(Mandatory)][object]$Repo, [Parameter(Mandatory)][object]$RepoDisk,
        [Parameter(Mandatory)][object]$Inspect, [Parameter(Mandatory)][object]$Targets
    )
    $choices = @($Targets.Data.Disks | ForEach-Object {
            [pscustomobject]@{
                Label = ('{0} ({1}, {2}, {3} partition(s)) - EVERYTHING ON IT WILL BE ERASED' -f
                    $_.Description, $_.BusType, $_.PartitionStyle, @($_.Partitions).Count)
                Value = $_
            }
        })
    Write-Host 'Choose the disk to ERASE and rebuild. The repository disk and unsafe disks are never offered.'
    Write-RecoveryTuiNotOffered -Items @($Targets.Data.ExcludedDisks) -Format { param($d) '{0} - {1}' -f $d.Description, $d.Reason }
    $hints = @($Targets.Data.ExcludedDisks | Select-Object -First 6 | ForEach-Object { '{0} - {1}' -f $_.Description, $_.Reason })
    $disk = Select-RecoveryTuiRestoreChoice -Choices $choices -Prompt 'Disk to ERASE number' `
        -EmptyMessage 'No disk can be wiped for this image.' -Hints $hints

    $simulated = Recovery.Commands\Invoke-RecoveryCommand -Name layout.simulate -Context $State.PlatformContext -Parameters @{
        TargetDiskStableId = $disk.StableId; TargetDiskSnapshot = $disk.Snapshot
        ImageSetId = $Image.ImageSetId; DesiredLayout = $disk.DesiredLayout; ProviderId = 'microsoft.storage'
    }
    if ($simulated.Status -ne 'Succeeded') { throw ('The disk layout could not be planned: ' + (Get-RecoveryTuiCommandFailureText $simulated)) }
    $plan = $simulated.Data
    $prepared = Recovery.Commands\Invoke-RecoveryCommand -Name operation.confirmation -Context $State.PlatformContext -Parameters @{ Plan = $plan }
    if ($prepared.Status -ne 'Succeeded' -or [string]::IsNullOrWhiteSpace([string]$prepared.Data.RequiredPhrase)) {
        throw 'The erase confirmation could not be prepared; nothing was changed.'
    }
    $challenge = $prepared.Data

    $lines = New-Object Collections.Generic.List[string]
    $lines.Add('')
    $lines.Add(('TARGET DISK - EVERYTHING ON IT WILL BE ERASED: {0}' -f $disk.Description))
    $lines.Add(('  Bus {0}, {1}, serial {2}' -f $disk.BusType, $disk.PartitionStyle, $(if ($disk.SerialNumber) { $disk.SerialNumber } else { '(none)' })))
    $lines.Add('  Partitions that will be destroyed:')
    if (@($disk.Partitions).Count -eq 0) { $lines.Add('    (none - the disk is empty)') }
    foreach ($partition in @($disk.Partitions)) {
        $lines.Add(('    {0}. {1} {2} {3}{4}{5}' -f $partition.PartitionNumber, (Format-RecoveryTuiRestoreSize $partition.SizeBytes),
                $partition.Role, $partition.FileSystem,
                $(if ($partition.Label) { " '$($partition.Label)'" } else { '' }),
                $(if ($partition.Root) { "  $($partition.Root)" } else { '' })))
    }
    $lines.Add('New layout:')
    foreach ($planned in @($plan.Parameters.PlannedPartitions)) {
        $lines.Add(('    {0}. {1} {2}{3}' -f $planned.Order, $planned.Role, (Format-RecoveryTuiRestoreSize $planned.SizeBytes),
                $(if ($planned.Filesystem) { ' ' + $planned.Filesystem } else { '' })))
    }
    $lines.Add(('    Unallocated: {0}' -f (Format-RecoveryTuiRestoreSize $plan.Parameters.UnallocatedBytes)))
    Write-RecoveryTuiOverwriteReview -Heading 'ERASE AND RESTORE - review' -Image $Image -Inspect $Inspect -Catalog $Catalog -TargetLines $lines.ToArray()
    $answer = ([string](Read-Host ('Erase Disk {0} and restore this image? [y/N]' -f $disk.DiskNumber))).Trim()
    if ($answer -notin @('y', 'yes')) { throw [OperationCanceledException]::new('Restore was cancelled. Nothing was erased or changed.') }

    Assert-RecoveryTuiOverwriteSourceCurrent -State $State -Catalog $Catalog -Image $Image -Inspect $Inspect

    Write-Host ('[WORKING] Erasing Disk {0} and rebuilding EFI/MSR/Windows' -f $disk.DiskNumber)
    $erase = Recovery.Commands\Invoke-RecoveryCommand -Name layout.execute -Context $State.PlatformContext -Parameters @{
        Plan = $plan; Challenge = $challenge; ConfirmedPlanId = $plan.OperationId; ConfirmationText = $challenge.RequiredPhrase
    }
    if ($erase.Status -notin @('Succeeded', 'SucceededWithWarnings')) {
        throw ('Erasing and rebuilding Disk {0} failed: {1}{2}The disk may be partly changed; inspect it in Storage Inventory before retrying.' -f
            $disk.DiskNumber, (Get-RecoveryTuiCommandFailureText $erase), "`n")
    }
    try {
        $layoutCheck = Recovery.Commands\Invoke-RecoveryCommand -Name layout.verify -Context $State.PlatformContext -Parameters @{
            VerificationPlan = $erase.Data.VerificationPlan }
        if ($layoutCheck.Status -ne 'Succeeded' -or -not $layoutCheck.Data.Passed) { throw 'The rebuilt disk layout did not pass verification.' }
        Write-Host '[OK] Disk rebuilt and layout verified'
        $target = Get-RecoveryTuiPreparedTarget -State $State -DiskStableId ([string]$disk.StableId)
        $restorePlan = New-RecoveryTuiRestoreSimulation -State $State -Catalog $Catalog -Image $Image -Repo $Repo -RepoDisk $RepoDisk `
            -Disk $target.Disk -WindowsPartition $target.Windows -WindowsRoot $target.WindowsRoot `
            -EfiPartition $target.Efi -EfiRoot $target.EfiRoot
    }
    catch {
        throw ("The disk was erased and rebuilt, but the restore did not start: {0}{1}The image is untouched in the repository. Fix the problem, then run Restore again with option 1 on the new empty Windows partition." -f
            $_.Exception.Message, "`n")
    }
    return Invoke-RecoveryTuiConfirmedRestore -State $State -Plan $restorePlan -PreApproved
}

function Invoke-RecoveryTuiReformatRestore {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State, [Parameter(Mandatory)][object]$Catalog, [Parameter(Mandatory)][object]$Image,
        [Parameter(Mandatory)][object]$Repo, [Parameter(Mandatory)][object]$RepoDisk,
        [Parameter(Mandatory)][object]$Inspect, [Parameter(Mandatory)][object]$Targets
    )
    $choices = @($Targets.Data.WindowsPartitions | ForEach-Object {
            $items = if ($_.Root) {
                try { '{0} item(s) will be erased' -f @(Get-ChildItem -LiteralPath $_.Root -Force -ErrorAction Stop).Count }
                catch { 'its contents could not be read' }
            }
            else { 'no drive letter, contents not shown' }
            [pscustomobject]@{
                Label = ('{0}{1}, {2} NTFS{3} - {4}' -f $_.Where, $(if ($_.Root) { ', ' + $_.Root } else { '' }),
                    (Format-RecoveryTuiRestoreSize $_.Partition.SizeBytes),
                    $(if ($_.Partition.FileSystemLabel) { " '$($_.Partition.FileSystemLabel)'" } else { '' }), $items)
                Value = $_
            }
        })
    Write-Host 'Choose the Windows partition to FORMAT. Its files are erased; other partitions on the disk are kept.'
    Write-RecoveryTuiNotOffered -Items @($Targets.Data.ExcludedPartitions) -Format { param($p) '{0} - {1}' -f $p.Where, $p.Reason }
    $hints = @($Targets.Data.ExcludedPartitions | Select-Object -First 6 | ForEach-Object { '{0} - {1}' -f $_.Where, $_.Reason })
    $selected = Select-RecoveryTuiRestoreChoice -Choices $choices -Prompt 'Partition to FORMAT number' `
        -EmptyMessage 'No Windows partition can be replaced for this image.' -Hints $hints
    $efiChoices = @($selected.EfiPartitions | ForEach-Object {
            [pscustomobject]@{
                Label = ('Disk {0}, EFI partition {1}, {2} - boot files will be created/replaced{3}' -f $_.Partition.DiskNumber,
                    $_.Partition.PartitionNumber, $(if ($_.Root) { $_.Root } else { '(no drive letter)' }),
                    $(if ($_.Root) { '' } else { '; a drive letter will be assigned' }))
                Value = $_
            }
        })
    $efi=$null;$efiPlan=$null
    if ($efiChoices.Count -eq 0) {
        $efiPlan=New-RecoveryTuiEfiPlan -State $State -Image $Image -Repo $Repo -RepoDisk $RepoDisk `
            -Target ([pscustomobject]@{Disk=$selected.Disk;Partition=$selected.Partition;Root=$selected.Root}) -Inspect $Inspect -WindowsWillBeFormatted
    } else {
        $efi = Select-RecoveryTuiRestoreChoice -Choices $efiChoices -Prompt 'EFI partition number' `
            -EmptyMessage 'No FAT32 EFI partition exists on that disk.'
    }

    $simulated = Recovery.Commands\Invoke-RecoveryCommand -Name restore.reformat.simulate -Context $State.PlatformContext -Parameters @{
        TargetDiskStableId = $selected.Disk.StableId; TargetPartitionStableId = $selected.Partition.StableId
        RepositoryDiskStableId = $RepoDisk.StableId; RepositoryPartitionStableId = $Repo.StableId
        ImageSetId = $Image.ImageSetId; ProviderId = 'microsoft.storage'
    }
    if ($simulated.Status -ne 'Succeeded') { throw ('The partition could not be planned for formatting: ' + (Get-RecoveryTuiCommandFailureText $simulated)) }
    $plan = $simulated.Data
    $prepared = Recovery.Commands\Invoke-RecoveryCommand -Name operation.confirmation -Context $State.PlatformContext -Parameters @{ Plan = $plan }
    if ($prepared.Status -ne 'Succeeded' -or [string]::IsNullOrWhiteSpace([string]$prepared.Data.RequiredPhrase)) {
        throw 'The format confirmation could not be prepared; nothing was changed.'
    }
    $challenge = $prepared.Data

    $lines = @(
        ''
        ('PARTITION TO FORMAT - ITS FILES WILL BE ERASED: {0}{1}, {2}' -f $selected.Where,
            $(if ($selected.Root) { ' (' + $selected.Root + ')' } else { '' }), (Format-RecoveryTuiRestoreSize $selected.Partition.SizeBytes))
        ('  On {0}; other partitions on this disk are kept.' -f $selected.Disk.FriendlyName)
    )
    if ($null -ne $efiPlan) { $lines+=@(Get-RecoveryTuiEfiReviewLines -Plan $efiPlan) }
    else { $lines+=('  EFI partition used for boot files: partition {0}{1}' -f $efi.Partition.PartitionNumber,$(if ($efi.Root) { ' ('+$efi.Root+')' } else { ' (drive letter will be assigned)' })) }
    Write-RecoveryTuiOverwriteReview -Heading 'FORMAT AND RESTORE - review' -Image $Image -Inspect $Inspect -Catalog $Catalog -TargetLines $lines
    $answer = ([string](Read-Host ('Format {0} and restore this image? [y/N]' -f $selected.Where))).Trim()
    if ($answer -notin @('y', 'yes')) { throw [OperationCanceledException]::new('Restore was cancelled. Nothing was erased or changed.') }

    Assert-RecoveryTuiOverwriteSourceCurrent -State $State -Catalog $Catalog -Image $Image -Inspect $Inspect

    Write-Host ('[WORKING] Formatting {0}' -f $selected.Where)
    $format = Recovery.Commands\Invoke-RecoveryCommand -Name restore.reformat.execute -Context $State.PlatformContext -Parameters @{
        Plan = $plan; Challenge = $challenge; ConfirmedPlanId = $plan.OperationId; ConfirmationText = $challenge.RequiredPhrase
    }
    if ($format.Status -ne 'Succeeded') {
        throw ('Formatting {0} failed: {1}{2}Inspect the partition in Storage Inventory before retrying.' -f
            $selected.Where, (Get-RecoveryTuiCommandFailureText $format), "`n")
    }
    try {
        Write-Host '[OK] Partition formatted'
        if ($null -ne $efiPlan) {
            Assert-RecoveryTuiOverwriteSourceCurrent -State $State -Catalog $Catalog -Image $Image -Inspect $Inspect
            $newEfiId=Invoke-RecoveryTuiEfiPlanExecution -State $State -Plan $efiPlan
            $efi=[pscustomobject]@{Partition=[pscustomobject]@{StableId=$newEfiId}}
        }
        $target = Get-RecoveryTuiPreparedTarget -State $State -DiskStableId ([string]$selected.Disk.StableId) `
            -WindowsPartitionStableId ([string]$selected.Partition.StableId) -EfiPartitionStableId ([string]$efi.Partition.StableId)
        $restorePlan = New-RecoveryTuiRestoreSimulation -State $State -Catalog $Catalog -Image $Image -Repo $Repo -RepoDisk $RepoDisk `
            -Disk $target.Disk -WindowsPartition $target.Windows -WindowsRoot $target.WindowsRoot `
            -EfiPartition $target.Efi -EfiRoot $target.EfiRoot
    }
    catch {
        throw ("The partition was formatted, but the restore did not start: {0}{1}The image is untouched in the repository. Fix the problem, then run Restore again with option 1 on that now-empty partition." -f
            $_.Exception.Message, "`n")
    }
    return Invoke-RecoveryTuiConfirmedRestore -State $State -Plan $restorePlan -PreApproved
}

function Invoke-RecoveryTuiRestoreOverwrite {
    <#
    .SYNOPSIS
    Restore options 2 and 3. The image is verified before anything is erased,
    one review names exactly what will be destroyed, and one Y approves the
    erase and the restore that follows.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [Parameter(Mandatory)][ValidateSet('Reformat', 'Wipe')][string]$Mode,
        [Parameter(Mandatory)][object]$Catalog,
        [Parameter(Mandatory)][object]$Image,
        [Parameter(Mandatory)][object]$Repo,
        [Parameter(Mandatory)][object]$RepoDisk
    )
    Write-Host 'Checking the image before anything is erased (this reads the whole image)...'
    $inspect = Recovery.Commands\Invoke-RecoveryCommand -Name restore.inspect -Context $State.PlatformContext -Parameters @{
        RepositoryId = $Catalog.Data.RepositoryId; RepositoryPath = $Catalog.Data.RepositoryPath
        ImageSetId = $Image.ImageSetId; ProviderId = 'microsoft.dism'
        VerificationAttemptId = [Guid](Get-RecoveryTuiPropertyValue $State 'RestoreVerificationAttemptId' ([Guid]::Empty))
    }
    if ($inspect.Status -ne 'Succeeded') {
        throw ("The image did not pass verification, so nothing was erased: {0}" -f (Get-RecoveryTuiCommandFailureText $inspect))
    }
    Write-Host ('[OK] Image verified; a restore needs about {0} free on the Windows partition.' -f
        (Format-RecoveryTuiRestoreSize $inspect.Data.Requirements.RequiredFreeBytes))
    $targets = Recovery.Commands\Invoke-RecoveryCommand -Name restore.targets -Context $State.PlatformContext -Parameters @{
        RepositoryDiskStableId = $RepoDisk.StableId; RepositoryPartitionStableId = $Repo.StableId
        RequiredWindowsBytes = [UInt64]$inspect.Data.Requirements.RequiredFreeBytes; ImageSetId = $Image.ImageSetId
    }
    if ($targets.Status -ne 'Succeeded') { throw (Get-RecoveryTuiCommandFailureText $targets) }
    if ($Mode -eq 'Wipe') {
        return Invoke-RecoveryTuiWipeRestore -State $State -Catalog $Catalog -Image $Image -Repo $Repo -RepoDisk $RepoDisk `
            -Inspect $inspect -Targets $targets
    }
    return Invoke-RecoveryTuiReformatRestore -State $State -Catalog $Catalog -Image $Image -Repo $Repo -RepoDisk $RepoDisk `
        -Inspect $inspect -Targets $targets
}
