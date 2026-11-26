function Invoke-RecoveryTuiDiskWipe {
    param([Parameter(Mandatory)][object]$State)
    $State.CurrentPageId='wipe-disk'
    $status='Cancelled'; $lines=@('Disk clearing cancelled. Nothing was changed.')
    try {
        $listed=Recovery.Commands\Invoke-RecoveryCommand -Name storage.wipe.targets -Context $State.PlatformContext
        if ($listed.Status -ne 'Succeeded') { throw ('Could not list disks: ' + (Get-RecoveryTuiDiskWipeError $listed)) }
        $hints=@($listed.Data.ExcludedDisks | ForEach-Object { '{0} - {1}' -f $_.Description,$_.Reason })
        Write-Host 'Wipe Disk - quick partition clear'
        Write-Host 'Leaves the disk blank for restore. Does not overwrite every sector.'
        foreach ($hint in $hints) { Write-Host ('  Not offered: ' + $hint) }
        $choices=@($listed.Data.Disks | ForEach-Object { [pscustomobject]@{ Label=('{0}; {1} partition(s)' -f $_.Description,$_.PartitionCount); Value=$_ } })
        $disk=Select-RecoveryTuiRestoreChoice -Choices $choices -Prompt 'Choose a disk' -EmptyMessage 'No disk can be safely cleared.' -Hints $hints
        $planned=Recovery.Commands\Invoke-RecoveryCommand -Name storage.wipe.plan -Context $State.PlatformContext -Parameters @{TargetDiskStableId=$disk.StableId}
        if ($planned.Status -ne 'Succeeded') { throw ('Could not plan disk clearing: ' + (Get-RecoveryTuiDiskWipeError $planned)) }
        $plan=$planned.Data; $target=$plan.Parameters.Target; $hardware=$target.Hardware
        Write-Host ''
        Write-Host 'REVIEW - ALL PARTITIONS ON THIS DISK WILL BE REMOVED'
        Write-Host ('  Disk {0}: {1}, {2}, {3}, serial {4}, ID {5}' -f $hardware.DiskNumber,$hardware.FriendlyName,(Format-RecoveryTuiRestoreSize $hardware.SizeBytes),$hardware.BusType,$hardware.SerialNumber,$target.StableId)
        foreach ($partition in @($target.Partitions)) {
            Write-Host ('  Partition {0}: {1}, {2} {3}, {4}' -f $partition.PartitionNumber,(Format-RecoveryTuiRestoreSize $partition.SizeBytes),$partition.FileSystem,$partition.Label,($partition.AccessPaths -join ', '))
        }
        if (@($target.Partitions).Count -eq 0) { Write-Host '  No existing partitions.' }
        foreach ($mutation in $plan.PlannedMutations) { Write-Host ('  ' + $mutation.Description) }
        foreach ($warning in $plan.Warnings) { Write-Host ('  ' + $warning) }
        $challenge=Recovery.Commands\Invoke-RecoveryCommand -Name operation.confirmation -Context $State.PlatformContext -Parameters @{Plan=$plan}
        if ($challenge.Status -ne 'Succeeded') { throw 'Could not bind confirmation to the reviewed disk.' }
        $answer=([string](Read-Host ('Clear every partition on disk {0}? Y to start; anything else cancels' -f $hardware.DiskNumber))).Trim()
        if ($answer -ine 'Y') { return $State }
        $result=Recovery.Commands\Invoke-RecoveryCommand -Name storage.wipe.execute -Context $State.PlatformContext -Parameters @{
            Plan=$plan; Challenge=$challenge.Data; ConfirmedPlanId=$plan.OperationId; ConfirmationText='Y'
        }
        $status=$result.Status
        if ($status -eq 'Succeeded') {
            $lines=@(('Disk {0} is RAW with no partitions; verified after rescan.' -f $result.Data.TargetDiskNumber),
                'Ready for a whole-disk restore from Deployment. No partitions were created.',
                'This was a quick partition clear, not a full zero-fill or secure erase.')
        } else { $lines=@(Get-RecoveryTuiDiskWipeError $result) }
    } catch [OperationCanceledException] { $status='Cancelled'; $lines=@('Disk selection cancelled. Nothing was changed.') }
    catch { $status='Failed'; $lines=@($_.Exception.Message) }
    finally { $State.CurrentViewModel=[pscustomobject]@{PageId='wipe-disk';Title='Wipe Disk';Status=$status;Lines=$lines} }
    return $State
}

function Get-RecoveryTuiDiskWipeError {
    param([object]$Result)
    $messages=@($Result.Errors | ForEach-Object { $_.Message })
    if ($messages.Count -eq 0) { return 'No further detail was reported.' }
    return $messages -join '; '
}
