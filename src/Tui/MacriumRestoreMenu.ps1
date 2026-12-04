function Get-PrimeTuiMacriumFailure {
    param([AllowNull()][object]$Result)
    $messages = @(@(Get-PrimeTuiPropertyValue $Result 'Errors' @()) | ForEach-Object { [string]$_.Message })
    if ($messages.Count -eq 0) { return 'No further detail was reported.' }
    return ($messages -join '; ')
}

function Select-PrimeTuiMacriumImage {
    <#
    .SYNOPSIS
    Lists .mrimg files found on connected drives and asks for one by number.
    A typed path is offered only when nothing was found. Blank cancels.
    #>
    param([Parameter(Mandatory)][object]$State)
    $files = @()
    try { $discovery = Get-PrimeTuiDeploymentDiscoveryParameters -State $State }
    catch { Write-Host $_.Exception.Message; $discovery = $null }
    if ($null -ne $discovery) {
        Write-Host 'Searching connected drives for Macrium Reflect images (.mrimg)...'
        $found = Prime.Commands\Invoke-PrimeCommand -Name restore.macrium.images -Context $State.PlatformContext -Parameters $discovery
        if ($found.Status -ne 'Succeeded') { throw ('The image search failed: ' + (Get-PrimeTuiMacriumFailure $found)) }
        $files = @($found.Data)
    }
    if ($files.Count -eq 0) {
        if ($null -ne $discovery) { Write-Host 'No .mrimg files were found in the top folders of connected drives.' }
        $typed = ([string](Read-Host 'Full path of the .mrimg file (blank to cancel)')).Trim().Trim('"')
        if ([string]::IsNullOrWhiteSpace($typed)) { throw [OperationCanceledException]::new('No image was selected. Nothing was changed.') }
        return $typed
    }
    $choices = @($files | ForEach-Object {
            [pscustomobject]@{ Label = ('{0}  ({1}, {2})' -f $_.Path, (Format-PrimeTuiRestoreSize $_.SizeBytes), $_.LastWriteUtc); Value = $_.Path }
        })
    return Select-PrimeTuiRestoreChoice -Choices $choices -Prompt 'Image number' -EmptyMessage 'No Macrium Reflect images were found.'
}

function Write-PrimeTuiMacriumImage {
    param([Parameter(Mandatory)][object]$Image)
    Write-Host ''
    Write-Host ('IMAGE  {0}' -f $Image.ImagePath)
    Write-Host ('       Macrium Reflect {0}, created {1} on {2}' -f $Image.ReflectVersion, $Image.CreatedAtUtc, $Image.ComputerName)
    Write-Host ('       Source disk: {0}, {1} ({2})' -f $Image.SourceDiskDescription, (Format-PrimeTuiRestoreSize $Image.OriginalDiskBytes), $Image.PartitionStyle)
    foreach ($partition in @($Image.Partitions)) {
        $letter = if ($partition.OriginalDriveLetter) { ' was ' + $partition.OriginalDriveLetter + ':' } else { '' }
        Write-Host ('       {0}. {1,-17} {2,-9} {3,10}{4}' -f $partition.Number, $partition.Role, $partition.FileSystem, (Format-PrimeTuiRestoreSize $partition.SizeBytes), $letter)
    }
    Write-Host ('       Data to restore: {0}' -f (Format-PrimeTuiRestoreSize $Image.RestoreBytes))
}

function Invoke-PrimeTuiMacriumRestore {
    <#
    .SYNOPSIS
    Restore a Macrium Reflect 8 full disk image to one whole disk: choose the
    image and the disk by number, review everything once and answer Y.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$State)
    $State.CurrentPageId = 'restore-mrimg'
    $status = 'Cancelled'
    $lines = @('Macrium image restore cancelled. Nothing was changed.')
    try {
        Write-Host 'EXPERIMENTAL MACRIUM RESTORE - use a disposable spare disk; native restore and Windows boot qualification are pending.'
        Write-Host 'Replaces everything on the selected whole disk with the imaged disk.'
        $path = Select-PrimeTuiMacriumImage -State $State
        $inspect = Prime.Commands\Invoke-PrimeCommand -Name restore.macrium.inspect -Context $State.PlatformContext -Parameters @{ ImagePath = $path }
        if ($inspect.Status -ne 'Succeeded') { throw ('The image could not be read: ' + (Get-PrimeTuiMacriumFailure $inspect)) }
        $image = $inspect.Data
        Write-PrimeTuiMacriumImage -Image $image
        if (-not $image.IsSupported) { throw ('This image cannot be restored: ' + (@($image.UnsupportedReasons) -join ' ')) }

        $targetParameters = Get-PrimeTuiDeploymentDiscoveryParameters -State $State
        $targetParameters.ImagePath = $image.ImagePath
        $targets = Prime.Commands\Invoke-PrimeCommand -Name restore.macrium.targets -Context $State.PlatformContext -Parameters $targetParameters
        if ($targets.Status -ne 'Succeeded') { throw ('Target disks could not be listed: ' + (Get-PrimeTuiMacriumFailure $targets)) }
        Write-Host ''
        Write-Host 'Which disk should receive the image? Everything on it will be erased.'
        $hints = @(@($targets.Data.ExcludedDisks) | Select-Object -First 6 | ForEach-Object { '  Not offered: {0} - {1}' -f $_.Description, $_.Reason })
        foreach ($hint in $hints) { Write-Host $hint }
        $choices = @(@($targets.Data.Disks) | ForEach-Object {
                [pscustomobject]@{ Label = ('{0}; {1}; {2}; serial {3}; {4} partition(s) now' -f $_.Description, $_.BusType, $_.PartitionStyle, $_.SerialNumber, $_.PartitionCount); Value = $_ }
            })
        $disk = Select-PrimeTuiRestoreChoice -Choices $choices -Prompt 'Disk number' -SingleChoiceLabel 'destination disk' -EmptyMessage ('No disk can receive this image (it needs {0}).' -f (Format-PrimeTuiRestoreSize $image.RequiredDiskBytes)) -Hints $hints

        $planned = Prime.Commands\Invoke-PrimeCommand -Name restore.macrium.plan -Context $State.PlatformContext -Parameters @{ ImagePath = $image.ImagePath; TargetDiskStableId = $disk.StableId }
        if ($planned.Status -ne 'Succeeded') { throw ('The restore could not be planned: ' + (Get-PrimeTuiMacriumFailure $planned)) }
        $plan = $planned.Data
        $target = $plan.Parameters.Target
        Write-Host ''
        Write-Host 'REVIEW'
        Write-Host ('  Target: disk {0}, {1}, {2}, {3}, serial {4}, ID {5}' -f $target.DiskNumber, $target.FriendlyName, (Format-PrimeTuiRestoreSize $target.SizeBytes), $target.BusType, $target.SerialNumber, $target.StableId)
        if (@($target.Partitions).Count -eq 0) { Write-Host '  The disk has no partitions now.' }
        else {
            Write-Host '  These partitions and all their data will be DESTROYED:'
            foreach ($existing in @($target.Partitions)) {
                $where = if (@($existing.AccessPaths).Count -gt 0) { ' ' + (@($existing.AccessPaths) -join ', ') } else { '' }
                Write-Host ('    partition {0}: {1} {2} {3}{4}' -f $existing.PartitionNumber, (Format-PrimeTuiRestoreSize $existing.SizeBytes), $existing.FileSystem, $existing.Label, $where)
            }
        }
        Write-Host '  New layout, exactly as imaged:'
        foreach ($partition in @($plan.Parameters.Image.Partitions)) {
            Write-Host ('    {0}. {1} {2} {3} at {4}' -f $partition.Number, $partition.Role, $partition.FileSystem, (Format-PrimeTuiRestoreSize $partition.SizeBytes), (Format-PrimeTuiRestoreSize $partition.OffsetBytes))
        }
        Write-Host ('  Image index checksum (MD5): {0}' -f $plan.Parameters.Image.IndexMd5)
        foreach ($mutation in @($plan.PlannedMutations)) { Write-Host ('  {0}. {1}' -f $mutation.Sequence, $mutation.Description) }
        foreach ($warning in @($plan.Warnings)) { Write-Host ('  Note: ' + $warning) }
        $challenge = Prime.Commands\Invoke-PrimeCommand -Name operation.confirmation -Context $State.PlatformContext -Parameters @{ Plan = $plan }
        if ($challenge.Status -ne 'Succeeded') { throw 'Could not bind the review to this restore plan.' }
        $confirmation=Read-PrimeTuiRestoreConfirmation -Prompt ('Erase disk {0} and restore this image' -f $target.DiskNumber)
        if (-not $confirmation.Confirmed) { return $State }

        $result = Prime.Commands\Invoke-PrimeCommand -Name restore.macrium.execute -Context $State.PlatformContext -Parameters @{
            Plan = $plan; Challenge = $challenge.Data; ConfirmedPlanId = $plan.OperationId; ConfirmationText = 'Y'
        }
        $status = $result.Status
        if ($status -eq 'Succeeded') {
            $lines = @(
                ('Restored {0} partition(s) to disk {1}; {2} written and read back.' -f $result.Data.PartitionsRestored, $result.Data.TargetDiskNumber, (Format-PrimeTuiRestoreSize $result.Data.ReadBackVerifiedBytes)),
                'Disk and partition IDs match the original, so Windows boot entries are unchanged.',
                'If the original disk is still connected, disconnect one of the two before starting Windows.',
                'Boot from the restored disk to confirm Windows starts; this tool does not test booting.'
            )
        }
        else { $lines = @('Restore failed: ' + (Get-PrimeTuiMacriumFailure $result)) }
    }
    catch [OperationCanceledException] {
        $status = 'Cancelled'; $lines = @($_.Exception.Message)
    }
    catch {
        $status = 'Failed'; $lines = @($_.Exception.Message)
    }
    finally {
        $State.CurrentViewModel = [pscustomobject]@{ PageId = 'restore-mrimg'; Title = 'Restore Macrium Reflect Image'; Status = $status; Lines = $lines }
    }
    if($status -eq 'Succeeded') {
        Set-PrimeTuiRestoreCompletion -State $State -CompletionAction $confirmation.CompletionAction `
            -Verified ((Get-PrimeTuiPropertyValue $result.Data 'ReadBackVerifiedBytes' 0) -gt 0)
    }
    return $State
}
