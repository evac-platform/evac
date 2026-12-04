function Select-PrimeTuiRestoreChoice {
    param(
        [object[]]$Choices,[string]$Prompt,
        [string]$EmptyMessage='No eligible choices are available. Restore requires prepared empty NTFS and accessible FAT32 EFI partitions.',
        [string[]]$Hints=@(),[string]$SingleChoiceLabel
    )
    if ($Choices.Count -eq 0) { throw ((@($EmptyMessage)+@($Hints)) -join "`n") }
    # Opt in only where the caller still reviews the operation before executing it.
    if ($Choices.Count -eq 1 -and $SingleChoiceLabel) {
        Write-Host ('Only eligible {0}: {1}' -f $SingleChoiceLabel,$Choices[0].Label)
        return $Choices[0].Value
    }
    for($i=0;$i -lt $Choices.Count;$i++) { Write-Host ('{0}. {1}' -f ($i+1),$Choices[$i].Label) }
    $answer=([string](Read-Host ($Prompt+' (blank to cancel)'))).Trim()
    if ([string]::IsNullOrWhiteSpace($answer)) { throw [OperationCanceledException]::new('Restore selection was cancelled. Nothing was changed.') }
    [int]$number=0
    if (-not [int]::TryParse($answer,[ref]$number) -or $number -lt 1 -or $number -gt $Choices.Count) { throw 'Select one displayed number.' }
    return $Choices[$number-1].Value
}

function Select-PrimeTuiCatalogImage {
    [CmdletBinding()]
    param([object]$Catalog, [string]$CaptureType)
    $choices=@($Catalog.Entries | Where-Object {
        $_.State -eq 'Available' -and
        ([string]::IsNullOrWhiteSpace($CaptureType) -or
            (Get-PrimeTuiPropertyValue $_ 'CaptureType' '') -eq $CaptureType)
    } | ForEach-Object {
        $name=[string](Get-PrimeTuiPropertyValue $_ 'FriendlyName' '')
        if ([string]::IsNullOrWhiteSpace($name)) { $name='Unnamed image' }
        [pscustomobject]@{Label=('{0} - {1} ({2})' -f $name,$_.ImageSetId,(Get-PrimeTuiPropertyValue $_ 'CaptureType' 'Image Set'));Value=$_}
    })
    $empty='No available images were found in the selected repository.'
    if ($CaptureType -eq 'GeneralizedDeployment') {
        $empty='No generalized deployment images are available. To restore an ordinary Windows capture, choose Deployment > Restore Windows Volume.'
    }
    return Select-PrimeTuiRestoreChoice -Choices $choices -Prompt 'Image number' -EmptyMessage $empty
}

function Get-PrimeTuiRestorePartitionRoot {
    param([object]$Partition)
    $roots=@($Partition.AccessPaths | Where-Object { [string]$_ -match '^[A-Za-z]:\\$' } | Select-Object -Unique)
    if ($roots.Count -eq 1 -and (Test-Path -LiteralPath $roots[0] -PathType Container)) { return [string]$roots[0] }
    return ''
}

function Get-PrimeTuiRestoreUnsafeReason {
    <#
    .SYNOPSIS
    Names the first safety flag that makes a disk or partition ineligible as a
    Restore target, or returns '' when it is eligible. Unknown values count as
    unsafe, as they do for eligibility itself.
    #>
    param([object[]]$Items)
    foreach($item in @($Items)) {
        foreach($flag in @('IsBoot','IsSystem','IsOffline','IsReadOnly')) {
            $value=Get-PrimeTuiPropertyValue $item $flag $null
            if ($value -isnot [bool]) { return ('{0} is unknown' -f $flag) }
            if ($value) { return ('{0} is set' -f $flag) }
        }
        if ((Get-PrimeTuiPropertyValue $item 'AddressableForMutation' $false) -ne $true) { return 'it cannot be addressed safely' }
        if (@(Get-PrimeTuiPropertyValue $item 'ProtectedReasons' @()) -contains 'TechnicianDefined') { return 'it is protected' }
    }
    return ''
}

function Invoke-PrimeTuiRestorePlan {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$State)
    $State.CurrentPageId='restore'
    $verificationAttempt=[Guid]::Empty
    try {
        $selection=Select-PrimeTuiRepository -State $State -Deployment
        if ([string]::IsNullOrWhiteSpace($selection.RepositoryPath)) { throw [OperationCanceledException]::new('No repository was selected. Nothing was changed.') }
        $catalog=Prime.Commands\Invoke-PrimeCommand -Name images.catalog -Context $State.PlatformContext -Parameters @{RepositoryPath=$selection.RepositoryPath}
        if ($catalog.Status -ne 'Succeeded') { throw 'The selected repository catalog could not be read.' }
        $State.LastImageRepositoryPath=$catalog.Data.RepositoryPath
        $images=@($catalog.Data.Entries | Where-Object { $_.State -eq 'Available' -and $_.CaptureType -eq 'WindowsVolumeCapture' } | ForEach-Object {
            $captured=[string](Get-PrimeTuiPropertyValue $_ 'CapturedAtUtc' '')
            if ([string]::IsNullOrWhiteSpace($captured)) { $captured='date unavailable' }
            $verified=[string](Get-PrimeTuiPropertyValue $_ 'VerifiedAtUtc' '')
            $verification=if ([string]::IsNullOrWhiteSpace($verified)) { 'capture verification passed' } else { 'verified '+$verified }
            [pscustomobject]@{Label=('{0} - captured {1}; {2} (Windows volume only)' -f $_.FriendlyName,$captured,$verification);Value=$_}
        })
        $image=Select-PrimeTuiRestoreChoice -Choices $images -Prompt 'Image number'
        $verificationAttempt=Prime.RestoreInspection\Start-PrimeRestoreVerificationAttempt
        Set-PrimeTuiStateValue $State 'RestoreVerificationAttemptId' $verificationAttempt
        $mode=Select-PrimeTuiRestoreMode
        $fresh=Prime.Commands\Invoke-PrimeCommand -Name storage.inventory -Context $State.PlatformContext
        if ($fresh.Status -ne 'Succeeded') { throw 'Fresh storage inventory failed.' }
        $inventory=$fresh.Data
        $repoPartitions=@($inventory.Partitions | Where-Object {
            $partition=$_
            @($partition.AccessPaths | Where-Object {
                $prefix=[IO.Path]::GetFullPath([string]$_).TrimEnd('\','/')+[IO.Path]::DirectorySeparatorChar
                [IO.Path]::GetFullPath($catalog.Data.RepositoryPath).StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)
            }).Count -gt 0
        })
        if ($repoPartitions.Count -ne 1) { throw 'The selected repository path cannot be bound to one fresh stable partition.' }
        $repo=$repoPartitions[0]
        $repoDisks=@($inventory.Disks | Where-Object { $_.DiskNumber -eq $repo.DiskNumber })
        if ($repoDisks.Count -ne 1 -or [string]::IsNullOrWhiteSpace($repo.StableId) -or [string]::IsNullOrWhiteSpace($repoDisks[0].StableId)) { throw 'Repository stable identity is unavailable.' }
        if ($mode -ne 'Existing') {
            return Invoke-PrimeTuiRestoreOverwrite -State $State -Mode $mode -Catalog $catalog -Image $image -Repo $repo -RepoDisk $repoDisks[0]
        }
        $windowsChoices=New-Object Collections.Generic.List[object]
        $windowsNotes=New-Object Collections.Generic.List[string]
        foreach($partition in @($inventory.Partitions)) {
            $disk=@($inventory.Disks | Where-Object { $_.DiskNumber -eq $partition.DiskNumber })
            # Only NTFS data partitions could have been a Windows target; others are not listed.
            if ($disk.Count -ne 1 -or $partition.PartitionRole -ne 'BasicData' -or $partition.FileSystem -ne 'NTFS') { continue }
            $where='Disk {0}, partition {1}' -f $partition.DiskNumber,$partition.PartitionNumber
            if ($disk[0].PartitionStyle -ne 'GPT') { $windowsNotes.Add("$where - the disk is $($disk[0].PartitionStyle), Restore needs GPT/UEFI"); continue }
            if ($partition.StableId -ieq $repo.StableId) { $windowsNotes.Add("$where - holds the image repository"); continue }
            $unsafe=Get-PrimeTuiRestoreUnsafeReason @($disk[0],$partition)
            if ($unsafe) { $windowsNotes.Add("$where - not eligible: $unsafe"); continue }
            $root=Get-PrimeTuiRestorePartitionRoot $partition
            if ([string]::IsNullOrWhiteSpace($root)) { $windowsNotes.Add("$where - needs exactly one drive letter (for example W:)"); continue }
            try { if (@(Get-ChildItem -LiteralPath $root -Force -ErrorAction Stop).Count -ne 0) { $windowsNotes.Add("$where, $root - not empty (Restore never clears a partition)"); continue } }
            catch { $windowsNotes.Add("$where, $root - could not be read"); continue }
            $windowsChoices.Add([pscustomobject]@{
                Label=('Disk {0} {1}, partition {2}, {3}, {4:N1} GiB - EMPTY' -f $disk[0].DiskNumber,$disk[0].FriendlyName,$partition.PartitionNumber,$root,($partition.SizeBytes/1GB))
                Value=[pscustomobject]@{Disk=$disk[0];Partition=$partition;Root=$root}
            })
        }
        Write-Host 'Choose a prepared EMPTY Windows target. Existing Windows/data partitions are excluded.'
        $windowsHints=@($windowsNotes | Select-Object -First 6)
        if ($windowsNotes.Count -gt 6) { $windowsHints+=('...and {0} more.' -f ($windowsNotes.Count-6)) }
        if ($windowsNotes.Count -eq 0) { $windowsHints=@('No NTFS data partitions were found on any disk.') }
        $windowsHints+='Prepare an empty GPT disk with an EFI and an NTFS partition first (see "Preparing an empty target" in docs/volume-restore.md).'
        $target=Select-PrimeTuiRestoreChoice -Choices $windowsChoices.ToArray() -Prompt 'Windows target number' -SingleChoiceLabel 'Windows target' `
            -EmptyMessage 'No empty Windows target is available. Restore needs an EMPTY NTFS partition with a drive letter on a GPT disk.' -Hints $windowsHints
        $existingEfi=@($inventory.Partitions | Where-Object { $_.DiskNumber -eq $target.Disk.DiskNumber -and $_.PartitionRole -eq 'EfiSystem' })
        if ($existingEfi.Count -eq 0) {
            return Invoke-PrimeTuiMissingEfiRestore -State $State -Catalog $catalog -Image $image -Repo $repo -RepoDisk $repoDisks[0] -Target $target
        }
        $efiNotes=New-Object Collections.Generic.List[string]
        $efiChoices=@($inventory.Partitions | Where-Object { $_.DiskNumber -eq $target.Disk.DiskNumber -and $_.PartitionRole -eq 'EfiSystem' -and $_.FileSystem -eq 'FAT32' } | ForEach-Object {
            $unsafe=Get-PrimeTuiRestoreUnsafeReason @($target.Disk,$_)
            if ($unsafe) {
                $efiNotes.Add(('Disk {0}, EFI partition {1} - not eligible: {2}' -f $_.DiskNumber,$_.PartitionNumber,$unsafe))
                return
            }
            $letters=@($_.AccessPaths | Where-Object { [string]$_ -match '^[A-Za-z]:\\$' })
            if ($letters.Count -gt 1) {
                $efiNotes.Add(('Disk {0}, EFI partition {1} - multiple drive letters; keep exactly one.' -f $_.DiskNumber,$_.PartitionNumber))
                return
            }
            $root=Get-PrimeTuiRestorePartitionRoot $_
            $displayRoot=if ([string]::IsNullOrWhiteSpace($root)) { 'drive letter will be assigned automatically' } else { $root }
            [pscustomobject]@{Label=('Disk {0}, EFI partition {1}, {2} - boot files will be created/replaced' -f $_.DiskNumber,$_.PartitionNumber,$displayRoot);Value=[pscustomobject]@{Partition=$_;Root=$root}}
        })
        if ($efiNotes.Count -eq 0) { $efiNotes.Add(('Disk {0} has no FAT32 EFI system partition.' -f $target.Disk.DiskNumber)) }
        $efi=Select-PrimeTuiRestoreChoice -Choices $efiChoices -Prompt 'EFI partition number' `
            -EmptyMessage 'No usable EFI partition is available on the target disk.' -Hints $efiNotes.ToArray()
        if ([string]::IsNullOrWhiteSpace($efi.Root)) {
            Write-Host 'Assigning a drive letter to the selected EFI partition; no partition is formatted or erased.'
            $prepared=Get-PrimeTuiPreparedTarget -State $State -DiskStableId ([string]$target.Disk.StableId) `
                -WindowsPartitionStableId ([string]$target.Partition.StableId) -EfiPartitionStableId ([string]$efi.Partition.StableId)
            $target=[pscustomobject]@{Disk=$prepared.Disk;Partition=$prepared.Windows;Root=$prepared.WindowsRoot}
            $efi=[pscustomobject]@{Partition=$prepared.Efi;Root=$prepared.EfiRoot}
        }
        Write-Host 'Inspecting the selected image and validating the empty target...'
        $plan=New-PrimeTuiRestoreSimulation -State $State -Catalog $catalog -Image $image -Repo $repo -RepoDisk $repoDisks[0] `
            -Disk $target.Disk -WindowsPartition $target.Partition -WindowsRoot $target.Root -EfiPartition $efi.Partition -EfiRoot $efi.Root
        return Invoke-PrimeTuiConfirmedRestore -State $State -Plan $plan
    }
    catch {
        $status=if ($_.Exception -is [OperationCanceledException]) { 'Cancelled' } else { 'Failed' }
        $messageLines=@([string]$_.Exception.Message -split "`r?`n")
        $State.CurrentViewModel=[pscustomobject]@{PageId='restore';Title='Restore Windows Volume';Status=$status;Lines=$messageLines}
        $history=[pscustomobject]@{Status=$status;Lines=$messageLines}
        $existing=@(Get-PrimeTuiPropertyValue $State.PlatformContext 'RestoreHistory' @())
        $State.PlatformContext | Add-Member -NotePropertyName RestoreHistory -NotePropertyValue @(@($existing | Select-Object -Last 9)+@($history)) -Force
        return $State
    }
    finally {
        if ($verificationAttempt -ne [Guid]::Empty) {
            Prime.RestoreInspection\Stop-PrimeRestoreVerificationAttempt -AttemptId $verificationAttempt
        }
        Set-PrimeTuiStateValue $State 'RestoreVerificationAttemptId' ([Guid]::Empty)
    }
}

function Invoke-PrimeTuiConfirmedRestore {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$State,[Parameter(Mandatory)][object]$Plan,[switch]$PreApproved,
        [ValidateSet('Stay','Reboot','Shutdown')][string]$CompletionAction='Stay')
    $lines=New-Object Collections.Generic.List[string]
    $status='Failed'
    $verifiedRestore=$false
    try {
        if ($Plan.OperationType -ne 'RestoreOfflineWindows' -or $Plan.Parameters.Source.CaptureType -ne 'WindowsVolumeCapture') { throw 'This review requires a Windows volume restore plan.' }
        $prepared=Prime.Commands\Invoke-PrimeCommand -Name operation.confirmation -Context $State.PlatformContext -Parameters @{Plan=$Plan}
        if ($prepared.Status -ne 'Succeeded') { throw 'Restore confirmation could not be prepared.' }
        $challenge=$prepared.Data
        if ([string]$challenge.OperationId -cne [string]$Plan.OperationId -or [string]::IsNullOrWhiteSpace($challenge.RequiredPhrase)) { throw 'Restore confirmation does not match this plan.' }
        $source=$Plan.Parameters.Source;$target=$Plan.Parameters.Target
        Write-Host 'Restore review' -ForegroundColor Yellow
        Write-Host "Image: $($source.ImageSetId), index $($source.ImageIndex), SHA-256 $($source.Sha256)"
        Write-Host "Repository: $($source.RepositoryPath), disk $($source.RepositoryDiskStableId), partition $($source.RepositoryPartitionStableId)"
        Write-Host "Target disk: $($target.DiskStableId)"
        Write-Host "EMPTY Windows partition: $($target.WindowsPartitionStableId) at $($target.WindowsRoot)"
        Write-Host "EFI partition: $($target.SystemPartitionStableId) at $($target.SystemRoot) - boot files will be created/replaced"
        Write-Host ('Required Windows free space: {0:N2} GiB (expanded image plus margin)' -f ($Plan.Parameters.Restore.RequiredFreeBytes/1GB))
        Write-Host "Scratch, native log and stage journals will be written outside the image repository at: $($Plan.Parameters.Restore.WorkRoot)"
        foreach($mutation in @($Plan.PlannedMutations)) { Write-Host ('{0}. {1}: {2} -> {3}' -f $mutation.Sequence,$mutation.Action,$mutation.Source,$mutation.Target) }
        Write-Host 'After application and boot-file creation, write restore evidence and run read-only structural verification.'
        if ($PreApproved) {
            Write-Host 'Windows volume only. Original EFI/MSR/WinRE contents are not restored.'
            Write-Host 'The target was prepared under the erase you approved; continuing with the restore without asking again.'
            $answer='y'
        }
        else {
            Write-Host 'Windows volume only. Original EFI/MSR/WinRE contents are not restored. No disk is formatted or repartitioned.'
            $confirmation=Read-PrimeTuiRestoreConfirmation -Prompt 'Restore and verify this Windows volume'
            $answer=if($confirmation.Confirmed){'y'}else{'n'}
            $CompletionAction=$confirmation.CompletionAction
        }
        if ($answer -notin @('y','yes')) { $status='Cancelled';$lines.Add('Restore was cancelled. Nothing was changed.') }
        else {
            $result=Prime.Commands\Invoke-PrimeCommand -Name restore.execute -Context $State.PlatformContext -Parameters @{
                Plan=$Plan;Challenge=$challenge;ConfirmedPlanId=$Plan.OperationId;ConfirmationText=$challenge.RequiredPhrase
            }
            $status=$result.Status
            $lines.Add("Restore diagnostics: $($Plan.Parameters.Restore.WorkRoot)")
            if ($status -in @('Succeeded','SucceededWithWarnings')) {
                $verification=$result.Data.VerificationPlan
                if ($verification.OperationType -ne 'VerifyOfflineVolumeRestore' -or
                    [string]$verification.Parameters.DeploymentOperationId -cne [string]$Plan.OperationId -or
                    $verification.Parameters.DeploymentPlanFingerprint -cne $challenge.PlanFingerprint) { throw 'Restore verification is not bound to the approved operation.' }
                $verified=Prime.Commands\Invoke-PrimeCommand -Name restore.verify -Context $State.PlatformContext -Parameters @{VerificationPlan=$verification}
                if ($verified.Status -eq 'Succeeded' -and $verified.Data.Passed) {
                    $verifiedRestore=$verified.Data.Passed -is [bool] -and $verified.Data.Passed
                    $status='SucceededWithWarnings';$lines.Add('Restore and offline structural verification passed. Windows boot must still be tested.')
                    $lines.Add("Restore evidence: $($result.Data.EvidencePath)")
                    foreach($note in @(Get-PrimeTuiPropertyValue $result 'Warnings' @() | Where-Object { [string]$_ -like 'The image already contained evidence*' })) { $lines.Add([string]$note) }
                } else {
                    $status='Failed'
                    foreach($check in @($verified.Data.Checks | Where-Object { -not $_.Passed })) { $lines.Add($check.Name+': '+$check.Detail) }
                    foreach($errorRecord in @($verified.Errors)) { $lines.Add($errorRecord.Message+' '+$errorRecord.TechnicalDetails) }
                }
            } else {
                foreach($errorRecord in @($result.Errors)) { $lines.Add($errorRecord.Message+' '+$errorRecord.TechnicalDetails) }
                $lines.Add('Inspect the target before retrying; partial changes may remain.')
            }
        }
    } catch { $status='Failed';$lines.Add($_.Exception.Message) }
    $State.CurrentViewModel=[pscustomobject]@{PageId='restore';Title='Restore Windows Volume';Status=$status;Lines=$lines.ToArray()}
    Set-PrimeTuiRestoreCompletion -State $State -CompletionAction $CompletionAction -Verified $verifiedRestore
    $history=[pscustomobject]@{Status=$status;Lines=$State.CurrentViewModel.Lines}
    $existing=@(Get-PrimeTuiPropertyValue $State.PlatformContext 'RestoreHistory' @())
    $State.PlatformContext | Add-Member -NotePropertyName RestoreHistory -NotePropertyValue @(@($existing | Select-Object -Last 9)+@($history)) -Force
    return $State
}
