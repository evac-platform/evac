function Invoke-PrimeTuiVhdxCapture {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$State)
    $State.CurrentPageId = 'capture-vhdx'
    $plan = $null
    $status = 'Cancelled'; $lines = @('Whole-disk capture cancelled; no capture was started.')
    try {
        $inventoryResult = Prime.Commands\Invoke-PrimeCommand -Name capture.vhdx.inventory -Context $State.PlatformContext
        if ($inventoryResult.Status -ne 'Succeeded') { throw ($inventoryResult.Errors.Message -join '; ') }
        $inventory = $inventoryResult.Data
        $disks = @($inventory.Disks)
        Write-Host 'WHOLE-DISK VHDX CAPTURE'
        Write-Host 'Cleanly shut down Windows, then boot EVAC Scout. Select ALL OS and application-data disks.'
        for ($i=0; $i -lt $disks.Count; $i++) {
            $disk = $disks[$i]
            Write-Host ('{0}. Disk {1}: {2}; {3:N2} GiB; {4}; {5}; ID {6}' -f ($i+1),$disk.DiskNumber,$disk.FriendlyName,($disk.SizeBytes/1GB),$disk.PartitionStyle,$disk.BusType,$disk.StableId)
        }
        if ($disks.Count -eq 0) { throw 'No eligible source disks were found.' }
        if ($disks.Count -eq 1) {
            Write-Host 'One source disk is available. Verify it in the capture review before starting.'
            $selected = @($disks[0])
        } else {
            $answer = ([string](Read-Host 'Source disk numbers from this list, separated by commas (blank cancels)')).Trim()
            if (-not $answer) { return $State }
            $selected = @()
            foreach ($entry in @($answer.Split(','))) {
                [int]$number = 0
                if (-not [int]::TryParse($entry.Trim(), [ref]$number) -or $number -lt 1 -or $number -gt $disks.Count) { throw 'Select source numbers from the displayed list.' }
                $selected += $disks[$number-1]
            }
        }
        if (@($selected.StableId | Select-Object -Unique).Count -ne $selected.Count) { throw 'Select each source disk only once.' }
        $destinations = @($inventory.Partitions | Where-Object {
            $_.FileSystem -eq 'NTFS' -and $_.IsReadOnly -eq $false -and $_.ParentDiskStableId -notin @($selected.StableId) -and
            @($_.AccessPaths | Where-Object { $_ -match '^[A-Za-z]:\\$' }).Count -gt 0
        })
        Write-Host 'Capture needs a separate destination disk. No partition will be formatted.'
        $choices = @($destinations | ForEach-Object {
            [pscustomobject]@{
                Label = ('Disk {0}, partition {1}, {2}; {3:N2} GiB free; ID {4}' -f $_.DiskNumber,$_.PartitionNumber,($_.AccessPaths -join ', '),($_.SizeRemainingBytes/1GB),$_.StableId)
                Value = $_
            }
        })
        try {
            $destination = Select-PrimeTuiRestoreChoice -Choices $choices -Prompt 'Destination partition number' -SingleChoiceLabel 'destination partition' -EmptyMessage 'No separate writable NTFS destination partition is available.'
        } catch [OperationCanceledException] { return $State }
        $access = @($destination.AccessPaths | Where-Object { $_ -match '^[A-Za-z]:\\$' })
        if ($access.Count -ne 1) { throw 'Destination needs one unambiguous drive-root access path; use the command API for other mounts.' }
        $name = ([string](Read-Host 'Capture name, for example Laptop (blank cancels)')).Trim()
        if (-not $name) { return $State }
        # The only capture mode: lock the selected NTFS volumes, take each disk
        # offline, and copy used space only. Windows (NTFS) disks only.
        $mode = 'UsedSpaceOffline'
        Write-Host 'Capture mode: used space of NTFS Windows disks; each source disk is taken offline and restored afterward.'
        $planned = Prime.Commands\Invoke-PrimeCommand -Name capture.vhdx.plan -Context $State.PlatformContext -Parameters @{
            SourceDiskStableId=@($selected.StableId); DestinationDiskStableId=$destination.ParentDiskStableId
            DestinationPartitionStableId=$destination.StableId; DestinationRoot=(Join-Path $access[0] 'EvacVhdxCaptures'); Name=$name; Mode=$mode
        }
        if ($planned.Status -ne 'Succeeded') { throw ($planned.Errors.Message -join '; ') }
        $plan = $planned.Data
        Write-Host ''
        Write-Host ('REVIEW: {0} ({1})' -f $plan.Parameters.Name,$mode)
        foreach ($source in @($plan.Parameters.Sources)) {
            $sourceDisk = @($selected | Where-Object StableId -eq $source.StableId)
            if ($sourceDisk.Count -eq 1) {
                Write-Host ('SOURCE: disk {0}, {1}' -f $sourceDisk[0].DiskNumber,$sourceDisk[0].FriendlyName)
            }
            Write-Host ('SOURCE ID {0}: {1:N2} GiB, {2}, {3}, {4} partitions -> {5}' -f $source.StableId,($source.SizeBytes/1GB),$source.PartitionStyle,$source.BootRecommendation,@($source.Partitions).Count,$source.FileName)
            Write-Host ('  Original flags: offline={0}, read-only={1}; these will be restored.' -f $source.OriginalIsOffline,$source.OriginalIsReadOnly)
            Write-Host ('  Estimated VHDX payload: {0:N2} GiB' -f ($source.SparsePayloadBytes/1GB))
        }
        Write-Host ('DESTINATION: disk {0}, partition {1}, {2}' -f $destination.DiskNumber,$destination.PartitionNumber,$access[0])
        Write-Host ('DESTINATION disk ID {0}, partition ID {1}' -f $plan.Parameters.DestinationDiskStableId,$plan.Parameters.DestinationPartitionStableId)
        Write-Host ('STAGING: '+$plan.Parameters.StagingPath)
        Write-Host ('FINAL:   '+$plan.Parameters.FinalPath)
        Write-Host ('Required free space: {0:N2} GiB including overhead.' -f ($plan.Parameters.RequiredFreeBytes/1GB))
        foreach ($mutation in @($plan.PlannedMutations)) { Write-Host ($mutation.Sequence.ToString()+'. '+$mutation.Description) }
        foreach ($warning in @($plan.Warnings)) { Write-Host $warning }
        $challenge = Prime.Commands\Invoke-PrimeCommand -Name operation.confirmation -Context $State.PlatformContext -Parameters @{Plan=$plan}
        if ($challenge.Status -ne 'Succeeded') { throw 'Could not bind the review to this capture plan.' }
        $answer = ([string](Read-Host 'Was Windows cleanly shut down, and should capture, verification and publication proceed? Y to start; anything else cancels')).Trim()
        if ($answer -ine 'Y') { return $State }
        $result = Prime.Commands\Invoke-PrimeCommand -Name capture.vhdx.execute -Context $State.PlatformContext -Parameters @{
            Plan=$plan;Challenge=$challenge.Data;ConfirmedPlanId=$plan.OperationId;ConfirmationText='Y';CleanShutdownConfirmed=$true
        }
        $status = $result.Status
        if ($status -eq 'Succeeded') {
            $lines = @('Verified whole-disk VHDX capture set: '+$result.Data.CaptureSetPath,
                ('Disks captured: '+$result.Data.DiskCount), 'VM boot and application/data validation are still required before cutover.')
        } else { $lines = @($result.Errors.Message)+@('Staging, if created: '+$plan.Parameters.StagingPath) }
    } catch {
        $status = 'Failed'; $lines = @($_.Exception.Message)
        if ($null -ne $plan) { $lines += 'Staging, if created: '+$plan.Parameters.StagingPath }
    } finally {
        $State.CurrentViewModel = [pscustomobject]@{PageId='capture-vhdx';Title='Whole-Disk VHDX Capture';Status=$status;Lines=$lines}
    }
    return $State
}
