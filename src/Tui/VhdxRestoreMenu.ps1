function Select-PrimeTuiVhdxCaptureFolder {
    param([Parameter(Mandatory)][object]$State)

    Write-Host 'Looking for VHDX captures in EvacVhdxCaptures at the top of each drive...'
    $discovery = Get-PrimeTuiDeploymentDiscoveryParameters -State $State
    $result = Prime.Commands\Invoke-PrimeCommand -Name restore.vhdx.images -Context $State.PlatformContext -Parameters $discovery
    if ($result.Status -ne 'Succeeded') { throw ($result.Errors.Message -join '; ') }
    $choices = @($result.Data | Where-Object { $null -ne $_ } | ForEach-Object {
        [pscustomobject]@{ Label = $_.CaptureSetPath; Value = $_.CaptureSetPath }
    })
    if ($choices.Count -eq 0) {
        return
    }
    return Select-PrimeTuiRestoreChoice -Choices $choices -Prompt 'Capture set number'
}


function Invoke-PrimeTuiVhdxRestore {
    [CmdletBinding()]param([Parameter(Mandatory)]$State)
    $State.CurrentPageId='restore-vhdx';$status='Cancelled';$lines=@('VHDX restore cancelled. No disk was written.')
    $completionAction='Stay';$verifiedRestore=$false
    try{
        $root = Select-PrimeTuiVhdxCaptureFolder -State $State
        if (-not $root) {
            $lines = @('No capture sets found in the top-level EvacVhdxCaptures folder.',
                'Connect your capture drive, press S in Deployment, and reopen VHDX restore.')
            return $State
        }
        $result=Prime.Commands\Invoke-PrimeCommand -Name restore.vhdx.sources -Context $State.PlatformContext -Parameters @{CaptureSetPath=$root}
        if($result.Status -ne 'Succeeded'){throw ($result.Errors.Message -join '; ')}
        $file=[string](Select-PrimeTuiRestoreChoice -Choices @($result.Data | ForEach-Object {[pscustomobject]@{Label=('{0}: {1:N2} GiB, {2}, {3}-byte sectors' -f $_.FileName,($_.SizeBytes/1GB),$_.PartitionStyle,$_.LogicalSectorSize);Value=$_.FileName}}) -Prompt 'Captured disk number' -SingleChoiceLabel 'captured disk' -EmptyMessage 'No verified captured disks found.')
        $targets = Get-PrimeTuiDeploymentDiscoveryParameters -State $State
        $targets.CaptureSetPath = $root
        $targets.ImageFileName = $file
        $result=Prime.Commands\Invoke-PrimeCommand -Name restore.vhdx.targets -Context $State.PlatformContext -Parameters $targets
        if($result.Status -ne 'Succeeded'){throw ($result.Errors.Message -join '; ')}
        foreach($excluded in @($result.Data.ExcludedDisks)){Write-Host ('Excluded disk {0}: {1}' -f $excluded.DiskNumber,$excluded.Reason)}
        $targetId=[string](Select-PrimeTuiRestoreChoice -Choices @($result.Data.Disks | ForEach-Object {[pscustomobject]@{Label=('Disk {0}, {1}, {2:N2} GiB, ID {3}; {4} partition(s)' -f $_.Disk.DiskNumber,$_.Disk.FriendlyName,($_.Disk.SizeBytes/1GB),$_.Disk.StableId,@($_.Partitions).Count);Value=$_.Disk.StableId}}) -Prompt 'Destination disk number' -SingleChoiceLabel 'destination disk' -EmptyMessage 'No safe matching-capacity destination disks are available.')
        $result=Prime.Commands\Invoke-PrimeCommand -Name restore.vhdx.plan -Context $State.PlatformContext -Parameters @{CaptureSetPath=$root;ImageFileName=$file;TargetDiskStableId=$targetId}
        if($result.Status -ne 'Succeeded'){throw ($result.Errors.Message -join '; ')}
        $plan=$result.Data
        Write-Host 'RESTORE VHDX TO DISK: ALL DESTINATION DATA WILL BE OVERWRITTEN'
        Write-Host ('SOURCE: '+([IO.Path]::Combine($root,$file)))
        Write-Host ('DESTINATION: disk {0}, ID {1}, {2:N2} GiB' -f $plan.Parameters.Target.DiskNumber,$targetId,($plan.Parameters.Target.SizeBytes/1GB))
        foreach($partition in @($plan.Parameters.TargetPartitions)){Write-Host ('  Existing partition {0}: offset {1}, size {2} bytes; will be overwritten.' -f $partition.PartitionNumber,$partition.OffsetBytes,$partition.SizeBytes)}
        foreach($step in @($plan.PlannedMutations)){Write-Host ($step.Sequence.ToString()+'. '+$step.Description)}
        foreach($warning in @($plan.Warnings)){Write-Host $warning}
        $challenge=Prime.Commands\Invoke-PrimeCommand -Name operation.confirmation -Context $State.PlatformContext -Parameters @{Plan=$plan}
        if($challenge.Status -ne 'Succeeded'){throw 'Could not bind confirmation to the reviewed disk overwrite.'}
        $confirmation=Read-PrimeTuiRestoreConfirmation -Prompt 'Overwrite this selected disk and verify the restore'
        if(-not $confirmation.Confirmed){return $State}
        $completionAction=$confirmation.CompletionAction
        $result=Prime.Commands\Invoke-PrimeCommand -Name restore.vhdx.execute -Context $State.PlatformContext -Parameters @{Plan=$plan;Challenge=$challenge.Data;ConfirmedPlanId=$plan.OperationId;ConfirmationText='Y'}
        $status=$result.Status
        $verifiedFlag=Get-PrimeTuiPropertyValue $result.Data 'Verified' $false
        $verifiedRestore=$status -eq 'Succeeded' -and $verifiedFlag -is [bool] -and $verifiedFlag
        if($status -eq 'Succeeded'){$lines=@('Logical disk restoration and read-back verified.','Destination remains offline. Boot it separately to verify Windows.','Restore other required disks separately for multi-disk captures.','Report: '+$result.Data.JournalPath)}
        else{$lines=@($result.Errors.Message);if($result.Data.JournalPath){$lines+='Report: '+$result.Data.JournalPath}}
    }catch{$status=if($_.Exception.Message -match 'cancelled'){'Cancelled'}else{'Failed'};$lines=@($_.Exception.Message)}
    finally{$State.CurrentViewModel=[pscustomobject]@{PageId='restore-vhdx';Title='Restore VHDX to Disk';Status=$status;Lines=$lines}}
    Set-PrimeTuiRestoreCompletion -State $State -CompletionAction $completionAction -Verified $verifiedRestore
    return $State
}
