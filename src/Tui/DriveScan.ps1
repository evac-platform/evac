function Start-PrimeTuiDriveScan {
    param([Parameter(Mandatory)][object]$State)
    if ($null -ne $State.DriveScan) { return }
    $State.DriveInventory = $null
    $State.DriveScanStatus = 'Scanning'
    $worker = [PowerShell]::Create()
    try {
        $path = Join-Path (Split-Path -Parent $PSScriptRoot) 'Storage/Prime.Storage.psd1'
        [void]$worker.AddScript({
                param($Path)
                $ErrorActionPreference = 'Stop'
                Import-Module $Path -ErrorAction Stop
                Prime.Storage\Get-PrimeStorageInventory
            }).AddArgument($path)
        $State.DriveScan = [pscustomobject]@{ Worker = $worker; Handle = $worker.BeginInvoke() }
    }
    catch {
        $State.DriveScanStatus = 'Failed'
        $worker.Dispose()
    }
}

function Complete-PrimeTuiDriveScan {
    param([Parameter(Mandatory)][object]$State)
    $scan = $State.DriveScan
    if ($null -eq $scan -or -not $scan.Handle.IsCompleted) { return $false }
    try {
        $result = @($scan.Worker.EndInvoke($scan.Handle))
        if ($result.Count -ne 1 -or $scan.Worker.HadErrors -or
                $null -eq $result[0].PSObject.Properties['Disks'] -or
                $null -eq $result[0].PSObject.Properties['Partitions']) {
            throw 'Drive scan did not produce an inventory.'
        }
        $State.DriveInventory = $result[0]
        $State.DriveScanStatus = 'Ready'
    }
    catch { $State.DriveScanStatus = 'Failed' }
    finally { Close-PrimeTuiDriveScan -State $State }
    return $true
}

function Close-PrimeTuiDriveScan {
    param([Parameter(Mandatory)][object]$State)
    $scan = $State.DriveScan
    if ($null -eq $scan) { return }
    try { $scan.Worker.Dispose() }
    finally { $State.DriveScan = $null }
}

function Get-PrimeTuiDriveScanStatusText {
    param([Parameter(Mandatory)][object]$State)
    switch (Get-PrimeTuiPropertyValue $State 'DriveScanStatus' 'Inactive') {
        'Scanning' { 'Detecting disks in the background...' }
        'Failed' { 'Disk detection failed. Press S to retry.' }
        'Ready' { 'Drives detected. Press S to rescan after plugging or unplugging.' }
    }
}

function Get-PrimeTuiDeploymentDiscoveryParameters {
    param([Parameter(Mandatory)][object]$State)
    # Only discovery commands receive this snapshot. Planning and execution
    # must rebind live source and target identities independently.
    if ($null -eq $State.PSObject.Properties['DriveScanStatus'] -or
            $State.DriveScanStatus -eq 'Inactive') { return @{} }
    [void](Complete-PrimeTuiDriveScan -State $State)
    if ($State.DriveScanStatus -ne 'Ready') {
        throw ((Get-PrimeTuiDriveScanStatusText -State $State) +
            ' Return to Deployment to check the scan or refresh drives.')
    }
    return @{ Inventory = $State.DriveInventory }
}
