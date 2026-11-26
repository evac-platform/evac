function Invoke-PrimeTuiTimeMenu {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    Import-Module (Join-Path $PSScriptRoot '../Core/Time/Prime.Time.psd1') -ErrorAction Stop
    $State.RenderInitialized = $false
    while ($true) {
        Write-Host 'Time & Date: 1. Set Date  2. Set Time  3. Set Time Zone'
        Write-Host '4. Synchronize from Network  5. Detailed Time Status  6. Back'
        $choice = Read-Host 'Option'
        if ($choice -in @('6', 'q', '')) { return $State }
        try {
            $status = Prime.Time\Get-PrimeTimeStatus
            switch ($choice) {
                '1' {
                    $value = Read-Host 'Date (yyyy-MM-dd; blank cancels)'
                    if ([string]::IsNullOrWhiteSpace($value)) { continue }
                    $date = [DateTime]::ParseExact($value, 'yyyy-MM-dd',
                        [Globalization.CultureInfo]::InvariantCulture)
                    $local = $date.Date.Add(([DateTime]$status.RuntimeLocalTime).TimeOfDay)
                }
                '2' {
                    $value = Read-Host 'Time (HH:mm:ss; blank cancels)'
                    if ([string]::IsNullOrWhiteSpace($value)) { continue }
                    $time = [DateTime]::ParseExact($value, 'HH:mm:ss',
                        [Globalization.CultureInfo]::InvariantCulture)
                    $local = ([DateTime]$status.RuntimeLocalTime).Date.Add($time.TimeOfDay)
                }
                '3' {
                    $zone = Read-Host 'Windows timezone ID (blank cancels)'
                    if ([string]::IsNullOrWhiteSpace($zone)) { continue }
                    $change = Prime.Time\Set-PrimeRuntimeTimeZone -TimeZoneId $zone
                    $status = Prime.Time\Get-PrimeTimeStatus
                    $status | Add-Member -NotePropertyName TimeZoneProvenance -NotePropertyValue ([pscustomobject]@{
                        Source='TechnicianSupplied'; Change=$change
                    }) -Force
                }
                '4' {
                    $status = Prime.Time\Initialize-PrimeTime -Force -SynchronizeFromNetwork
                    $syncStatus = if ($status.SynchronizationSucceeded) { 'Succeeded' } else { 'Failed' }
                    Write-Host ("Network time sync: {0}. {1}" -f $syncStatus,$status.SynchronizationDetail)
                    $State.LastOperationResult = [pscustomobject]@{
                        Name='Network time sync'; Status=$syncStatus; Detail=$status.SynchronizationDetail
                    }
                }
                '5' { $status | Format-List * | Out-Host }
                default { continue }
            }
            if ($choice -in @('1', '2')) {
                $local = [DateTime]::SpecifyKind($local, [DateTimeKind]::Unspecified)
                $zoneInfo = [TimeZoneInfo]::Local
                if ($zoneInfo.IsInvalidTime($local) -or $zoneInfo.IsAmbiguousTime($local)) {
                    throw 'This local time is invalid or ambiguous at a DST transition. Use an explicit DateTimeOffset in the diagnostic shell.'
                }
                $correct = New-Object DateTimeOffset($local, $zoneInfo.GetUtcOffset($local))
                $plan = Prime.Time\New-PrimeManualTimeCorrectionPlan `
                    -CorrectTime $correct -Reason 'Technician Time & Date menu'
                $plan | Format-List CurrentRuntimeUtcTime,TargetUtcTime,RequiredConfirmation | Out-Host
                $confirmation = Read-Host 'Type the exact confirmation (blank cancels)'
                if ([string]::IsNullOrWhiteSpace($confirmation)) { continue }
                $status = Prime.Time\Set-PrimeManualTime -Plan $plan -ConfirmationText $confirmation
            }
            $State.PlatformContext | Add-Member -NotePropertyName Time -NotePropertyValue $status -Force
        }
        catch { Write-Host "Time operation failed: $($_.Exception.Message)" }
    }
}
