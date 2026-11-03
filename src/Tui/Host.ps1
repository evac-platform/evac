function ConvertFrom-RecoveryTuiKey {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$KeyInfo)

    $keyProperty = $KeyInfo.PSObject.Properties['Key']
    $keyName = if ($null -eq $keyProperty) { $null } else {
        [string]$keyProperty.Value
    }
    switch ($keyName) {
        'UpArrow' { return 'Up' }
        'DownArrow' { return 'Down' }
        'Enter' { return 'Open' }
        'Escape' { return 'Home' }
        'Q' { return 'Quit' }
        'R' { return 'Refresh' }
        'Backspace' { return 'Backspace' }
    }

    $virtualKeyProperty = $KeyInfo.PSObject.Properties['VirtualKeyCode']
    if ($null -ne $virtualKeyProperty) {
        switch ([int]$virtualKeyProperty.Value) {
            38 { return 'Up' }
            40 { return 'Down' }
            13 { return 'Open' }
            27 { return 'Home' }
            81 { return 'Quit' }
            82 { return 'Refresh' }
            8 { return 'Backspace' }
        }
    }

    $characterProperty = $KeyInfo.PSObject.Properties['Character']
    if ($null -eq $characterProperty) {
        $characterProperty = $KeyInfo.PSObject.Properties['KeyChar']
    }
    $character = if ($null -eq $characterProperty) { [char]0 } else {
        [char]$characterProperty.Value
    }
    if ($character -ge '0' -and $character -le '9') {
        return 'Digit:{0}' -f [string]$character
    }
    if ([char]::ToUpperInvariant($character) -eq 'Q') { return 'Quit' }
    if ([char]::ToUpperInvariant($character) -eq 'R') { return 'Refresh' }
    return $null
}

function Write-RecoveryTuiFrame {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [Parameter(Mandatory)][object]$RawUI,
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [AllowEmptyString()]
        [string[]]$Lines,
        [Parameter(Mandatory)][int]$Width
    )

    # Console writes dominate redraw cost (one Write-Host per row is ~7 ms in
    # WinPE), so build the padded frame once, skip identical frames, and
    # repaint only the rows that changed since the last frame (typically just
    # the clock). Any doubt falls back to a clear-and-repaint of the full frame.
    $padded = New-Object 'string[]' $Lines.Count
    for ($row = 0; $row -lt $Lines.Count; $row++) {
        $padded[$row] = ([string]$Lines[$row]).PadRight($Width)
    }
    $previous = Get-RecoveryTuiPropertyValue $State 'LastFrame'
    $canDiff = $State.RenderInitialized -and $null -ne $previous -and
        @($previous).Count -eq $padded.Length
    if ($canDiff) {
        try {
            $changed = $false
            $row = 0
            while ($row -lt $padded.Length) {
                if ($previous[$row] -ceq $padded[$row]) { $row++; continue }
                $end = $row
                while (($end + 1) -lt $padded.Length -and
                        $previous[$end + 1] -cne $padded[$end + 1]) { $end++ }
                $RawUI.CursorPosition = New-Object `
                    System.Management.Automation.Host.Coordinates(0, $row)
                Write-Host -NoNewline ([string]::Join("`n",
                        $padded[$row..$end]))
                $changed = $true
                $row = $end + 1
            }
            if ($changed) {
                # Leave the cursor below the frame so prompts never overwrite it.
                $RawUI.CursorPosition = New-Object `
                    System.Management.Automation.Host.Coordinates(
                        0, $padded.Length)
            }
            Set-RecoveryTuiStateValue $State 'LastFrame' $padded
            $State.RenderedLineCount = $padded.Length
            return
        }
        catch { $State.RenderInitialized = $false }
    }

    if (-not $State.RenderInitialized) {
        Clear-Host
        $State.RenderInitialized = $true
    }
    else {
        try {
            $RawUI.CursorPosition = New-Object `
                System.Management.Automation.Host.Coordinates(0, 0)
        }
        catch {
            Clear-Host
        }
    }
    Write-Host ([string]::Join("`n", $padded))
    Set-RecoveryTuiStateValue $State 'LastFrame' $padded
    $State.RenderedLineCount = $padded.Length
}

function Set-RecoveryTuiStateValue {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [Parameter(Mandatory)][string]$Name,
        [AllowNull()][object]$Value
    )

    if ($null -ne $State.PSObject.Properties[$Name]) {
        $State.$Name = $Value
    }
    else {
        $State | Add-Member -NotePropertyName $Name -NotePropertyValue $Value
    }
}

function Show-RecoveryTuiLoading {
    <#
    .SYNOPSIS
    Paints an immediate "Loading..." frame before a slow page command runs so a
    keypress is acknowledged at once. Pages served from a fresh cache, and
    interactive workflows that print their own progress, are left alone.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [Parameter(Mandatory)][object]$RawUI,
        [int]$Width,
        [int]$Height,
        [ValidateSet('Open', 'Home', 'Refresh')][string]$Action = 'Open'
    )

    $pageId = switch ($Action) {
        'Home' { 'home' }
        'Refresh' { [string]$State.CurrentPageId }
        default { [string]@($State.Pages)[$State.SelectedIndex].Id }
    }
    $page = @($State.Pages | Where-Object Id -eq $pageId)
    if ($page.Count -ne 1 -or [int]$page[0].CacheSeconds -le 0) { return }
    if ($Action -ne 'Refresh' -and
            $null -ne (Get-RecoveryTuiCachedViewModel -State $State -Page $page[0])) {
        return
    }
    $State.LastMessage = 'Loading {0}...' -f $page[0].Title
    $screen = @(Format-RecoveryTuiScreen -State $State -Width $Width -Height $Height)
    Write-RecoveryTuiFrame -State $State -RawUI $RawUI -Lines $screen -Width $Width
}

function Start-RecoveryTuiConnectivityRefresh {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    if ($null -ne $State.ConnectivityRefresh) { return $State }
    $modulePath = Join-Path (Split-Path -Parent $PSScriptRoot) `
        'Networking/Recovery.Networking.psd1'
    # One long-lived runspace: the module is imported on the first probe only,
    # instead of creating a runspace and re-importing the module every cycle.
    $runspace = Get-RecoveryTuiPropertyValue $State 'ConnectivityRunspace'
    if ($null -eq $runspace) {
        $runspace = [runspacefactory]::CreateRunspace()
        $runspace.Open()
        Set-RecoveryTuiStateValue $State 'ConnectivityRunspace' $runspace
    }
    $worker = [PowerShell]::Create()
    $worker.Runspace = $runspace
    [void]$worker.AddScript({
            param($Path)
            if (-not (Get-Module -Name 'Recovery.Networking')) {
                Import-Module $Path -ErrorAction Stop
            }
            Recovery.Networking\Get-RecoveryNetworkConnectivitySnapshot
        }).AddArgument($modulePath)
    $State.ConnectivityRefresh = [pscustomobject]@{
        Worker = $worker
        Handle = $worker.BeginInvoke()
    }
    return $State
}

function Complete-RecoveryTuiConnectivityRefresh {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $refresh = $State.ConnectivityRefresh
    if ($null -eq $refresh -or -not $refresh.Handle.IsCompleted) { return $false }
    try {
        $output = @($refresh.Worker.EndInvoke($refresh.Handle))
        if ($output.Count -gt 0 -and $null -ne $output[-1].Connectivity) {
            $snapshot = $output[-1]
            $State.NetworkConnectivity = $snapshot.Connectivity
            $State.PlatformContext | Add-Member `
                -NotePropertyName Networking `
                -NotePropertyValue $snapshot.Inventory -Force
            $State.PlatformContext | Add-Member `
                -NotePropertyName NetworkConnectivity `
                -NotePropertyValue $snapshot.Connectivity -Force
        }
    }
    catch { $State.LastMessage = '[WARN] Connectivity refresh failed; cached state retained.' }
    finally {
        $refresh.Worker.Dispose()
        $State.ConnectivityRefresh = $null
        $State.NextConnectivityRefreshAtUtc = [DateTime]::UtcNow.AddSeconds(
            [int]$State.ConnectivityRefreshIntervalSeconds)
    }
    return $true
}

function Read-RecoveryTuiKeyWithRefresh {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [Parameter(Mandatory)][object]$RawUI,
        [int]$Width,
        [int]$Height
    )

    if ($null -eq $RawUI.PSObject.Properties['KeyAvailable']) {
        return $RawUI.ReadKey('NoEcho,IncludeKeyDown')
    }
    while ($true) {
        $changed = Complete-RecoveryTuiConnectivityRefresh -State $State
        if ($null -eq $State.ConnectivityRefresh -and
                [DateTime]::UtcNow -ge $State.NextConnectivityRefreshAtUtc) {
            [void](Start-RecoveryTuiConnectivityRefresh -State $State)
        }
        $clock = Get-RecoveryTuiClockText -State $State
        if ($changed -or $clock -ne $State.LastClockText) {
            $State.LastClockText = $clock
            $screen = @(Format-RecoveryTuiScreen -State $State `
                    -Width $Width -Height $Height)
            Write-RecoveryTuiFrame -State $State -RawUI $RawUI `
                -Lines $screen -Width $Width
        }
        try {
            if ($RawUI.KeyAvailable) {
                return $RawUI.ReadKey('NoEcho,IncludeKeyDown')
            }
        }
        catch { return $RawUI.ReadKey('NoEcho,IncludeKeyDown') }
        Start-Sleep -Milliseconds 100
    }
}

function Start-RecoveryTui {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$PlatformContext)

    if ($null -eq $Host -or $null -eq $Host.UI -or
            $null -eq $Host.UI.RawUI) {
        throw 'A console host with keyboard input is required for the TUI.'
    }
    $state = New-RecoveryTuiState -PlatformContext $PlatformContext
    [void](Set-RecoveryTuiPage -State $state -PageId 'home')
    while ($state.IsRunning) {
        $screenWidth = 78
        $screenHeight = 30
        $windowSize = $Host.UI.RawUI.PSObject.Properties['WindowSize']
        if ($null -ne $windowSize -and $null -ne $windowSize.Value) {
            $screenWidth = [Math]::Max(40,
                [Math]::Min(160, [int]$windowSize.Value.Width - 1))
            $screenHeight = [Math]::Max(16,
                [Math]::Min(200, [int]$windowSize.Value.Height - 1))
        }
        $screen = @(Format-RecoveryTuiScreen -State $state `
                -Width $screenWidth -Height $screenHeight)
        Write-RecoveryTuiFrame -State $state -RawUI $Host.UI.RawUI `
            -Lines $screen -Width $screenWidth
        $key = Read-RecoveryTuiKeyWithRefresh -State $state `
            -RawUI $Host.UI.RawUI -Width $screenWidth -Height $screenHeight
        $action = ConvertFrom-RecoveryTuiKey -KeyInfo $key
        if ($action -like 'Digit:*') {
            $digit = $action.Substring(6)
            $candidate = $state.NumberBuffer + $digit
            $number = 0
            if ($candidate.Length -le $state.Pages.Count.ToString().Length -and
                    [int]::TryParse($candidate, [ref]$number) -and
                    $number -ge 1 -and $number -le $state.Pages.Count) {
                $state.NumberBuffer = $candidate
                $state.LastMessage = $null
            }
            else {
                $state.NumberBuffer = ''
                $state.LastMessage = "No option $candidate. Enter 1-$($state.Pages.Count)."
            }
        }
        elseif ($action -eq 'Backspace') {
            if ($state.NumberBuffer.Length -gt 0) {
                $state.NumberBuffer = $state.NumberBuffer.Substring(
                    0, $state.NumberBuffer.Length - 1)
            }
        }
        elseif ($action -eq 'Open' -and $state.NumberBuffer.Length -gt 0) {
            $selected = [int]$state.NumberBuffer - 1
            $state.NumberBuffer = ''
            $state.SelectedIndex = $selected
            $state.LastMessage = $null
            Show-RecoveryTuiLoading -State $state -RawUI $Host.UI.RawUI `
                -Width $screenWidth -Height $screenHeight
            [void](Invoke-RecoveryTuiAction -State $state -Action Open)
        }
        elseif ($action -eq 'Open' -and $state.CurrentPageId -eq 'analytics' -and
                $state.Pages[$state.SelectedIndex].Id -eq 'analytics') {
            [void](Invoke-RecoveryTuiAnalyticsDump -State $state)
            [void](Clear-RecoveryTuiPageCache -State $state)
        }
        elseif ($action -eq 'Open' -and $state.CurrentPageId -eq 'drivers' -and
                $state.Pages[$state.SelectedIndex].Id -eq 'drivers') {
            [void](Invoke-RecoveryTuiAutomaticDriverRecovery -State $state)
            [void](Clear-RecoveryTuiPageCache -State $state)
        }
        elseif ($null -ne $action) {
            $state.NumberBuffer = ''
            $state.LastMessage = $null
            if ($action -in @('Open', 'Home', 'Refresh')) {
                Show-RecoveryTuiLoading -State $state -RawUI $Host.UI.RawUI `
                    -Width $screenWidth -Height $screenHeight -Action $action
            }
            [void](Invoke-RecoveryTuiAction -State $state -Action $action)
        }
    }
    if ($null -ne $state.ConnectivityRefresh) {
        try { $state.ConnectivityRefresh.Worker.Stop() } catch {}
        $state.ConnectivityRefresh.Worker.Dispose()
        $state.ConnectivityRefresh = $null
    }
    $runspace = Get-RecoveryTuiPropertyValue $state 'ConnectivityRunspace'
    if ($null -ne $runspace) {
        try { $runspace.Dispose() } catch {}
        $state.ConnectivityRunspace = $null
    }
    return $state
}

function Invoke-RecoveryTuiAutomaticDriverRecovery {
    <#
    .SYNOPSIS
    Finds and loads compatible drivers for every missing-driver device, not
    just network adapters, before falling back to the explicit NIC-focused
    Invoke-RecoveryTuiDriverLoad flow for any target that remains unresolved.
    #>
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State, [string]$SearchRoot)

    $State.RenderInitialized = $false
    $State.CurrentPageId = 'drivers'
    $recoverParameters = @{}
    if (-not [string]::IsNullOrWhiteSpace($SearchRoot)) {
        $recoverParameters.SearchRoot = $SearchRoot
        Write-Host "[WORKING] Load matching drivers from $SearchRoot"
    }
    else {
        $start = Read-Host 'Find and load recovery-relevant drivers? (y = offline Windows, u = USB/external drive, N = cancel)'
        if ($start -match '^(?i)u(?:sb)?$') { return Invoke-RecoveryTuiExternalDriverRecovery -State $State }
        if ($start -notmatch '^(?i)y(?:es)?$') { return $State }
        Write-Host '[WORKING] Search offline Windows for compatible drivers'
    }
    $result = Recovery.Commands\Invoke-RecoveryCommand `
        -Name 'drivers.auto.recover' -Context $State.PlatformContext `
        -Parameters $recoverParameters
    if ($result.Status -eq 'Failed' -and $null -eq $result.Data) {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId='drivers'; Title='Automatic Driver Recovery'; Status='Failed'
            Lines=@($result.Errors | ForEach-Object { $_.Message })
        }
        $State.LastOperationResult = [pscustomobject]@{
            Name='LastRecovery'; Status='FAIL'; Detail='Automatic driver recovery did not complete.'
        }
        return $State
    }
    $historyProperty = $State.PlatformContext.PSObject.Properties[
        'DriverRecoveryHistory']
    $history = @(if ($null -ne $historyProperty) {
            @($historyProperty.Value)
        }) + @($result.Data)
    $history = @($history | Select-Object -Last 10)
    if ($null -eq $historyProperty) {
        $State.PlatformContext | Add-Member -NotePropertyName `
            DriverRecoveryHistory -NotePropertyValue $history
    }
    else { $State.PlatformContext.DriverRecoveryHistory=$history }
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("Targets: $($result.Data.TargetCount)  Recovered: $($result.Data.RecoveredCount)  Unresolved: $($result.Data.FailedCount)")
    foreach ($device in @($result.Data.Devices)) {
        $name = [string]$device.Target.FriendlyName
        if ([string]::IsNullOrWhiteSpace($name)) { $name=[string]$device.Target.InstanceId }
        $lines.Add("$($device.Target.Category): $name - $($device.State)")
        foreach ($attempt in @($device.Attempts)) {
            $lines.Add(('  Candidate {0}/{1}: {2}' -f $attempt.AttemptNumber,
                @($device.Candidates).Count,
                $(if ($attempt.VerificationSucceeded) {'device started'}
                    elseif ($attempt.DrvloadSucceeded) {'loaded but did not start device'}
                    else {'load failed'})))
        }
    }
    if ([string]$result.Data.Status -eq 'NothingToDo') {
        $lines.Add('No recovery-relevant device currently has missing-driver ProblemCode 28.')
    }
    if ([int]$result.Data.FailedCount -gt 0) {
        $fallback = Read-Host `
            'Some targets remain unresolved. y = enter an INF path, u = search a USB/external drive, N = stop'
        if ($fallback -match '^(?i)u(?:sb)?$') {
            return Invoke-RecoveryTuiExternalDriverRecovery -State $State
        }
        if ($fallback -match '^(?i)y(?:es)?$') {
            return Invoke-RecoveryTuiDriverLoad -State $State
        }
    }
    if (@($result.Data.Devices | Where-Object {
                $_.State -eq 'Recovered' -and $_.Target.Category -eq 'Storage'
            }).Count -gt 0) {
        $lines.Add('Storage driver loaded: reopen the Storage or Windows pages to rescan disks.')
    }
    $networkRecovered = @($result.Data.Devices | Where-Object {
            $_.State -eq 'Recovered' -and $_.Target.Category -eq 'Network'
        }).Count -gt 0
    if ($networkRecovered) {
        Write-Host '[WORKING] Continue network and trusted-time initialization'
        $network = Recovery.Commands\Invoke-RecoveryCommand `
            -Name 'network.recover' -Context $State.PlatformContext `
            -Parameters @{
                DriverLoadResult=$result.Data
                ConnectivityTarget='1.1.1.1'
                DnsName='www.microsoft.com'
            }
        if ($network.Status -eq 'Succeeded') {
            $State.PlatformContext | Add-Member -NotePropertyName Networking `
                -NotePropertyValue $network.Data.AfterInventory -Force
            $State.NetworkConnectivity = $network.Data.Connectivity
            $State.PlatformContext | Add-Member -NotePropertyName NetworkConnectivity `
                -NotePropertyValue $network.Data.Connectivity -Force
            if ($null -ne $network.Data.Time) {
                $State.PlatformContext | Add-Member -NotePropertyName Time `
                    -NotePropertyValue $network.Data.Time -Force
            }
            $State.NextConnectivityRefreshAtUtc = [DateTime]::UtcNow
            $lines.Add("Network state: $($network.Data.Connectivity.State)")
            $lines.Add("Timestamps trusted: $($network.Data.Time.TimestampsTrusted)")
            $State.LastOperationResult = [pscustomobject]@{
                Name='LastRecovery'; Status='OK'
                Detail="$($network.Data.Device) NET=$($network.Data.Connectivity.State)"
            }
        }
        else {
            $lines.Add('Driver started, but network initialization needs review.')
            $State.LastOperationResult = [pscustomobject]@{
                Name='LastRecovery'; Status='FAIL'
                Detail="DriverInitialization PnPCode=$($network.Data.PnPCode)"
            }
        }
    }
    $State.CurrentViewModel = [pscustomobject][ordered]@{
        PageId='drivers'; Title='Automatic Driver Recovery'
        Status=[string]$result.Status; Lines=$lines.ToArray()
    }
    return $State
}

function Invoke-RecoveryTuiExternalDriverRecovery {
    <#
    .SYNOPSIS
    Recursively searches one technician-selected drive (for example a USB stick)
    for drivers matching devices that are missing drivers, previews the matches,
    and loads them only after an explicit yes. Never picks a drive on its own.
    #>
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $State.RenderInitialized = $false
    $State.CurrentPageId = 'drivers'
    Write-Host '[WORKING] List drives that can be searched'
    $listing = Recovery.Commands\Invoke-RecoveryCommand `
        -Name 'drivers.external.sources' -Context $State.PlatformContext
    $sources = @(if ($listing.Status -eq 'Succeeded' -and $null -ne $listing.Data) { @($listing.Data.Sources) })
    $failure = {
        param($Lines)
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId='drivers'; Title='Drivers From External Drive'; Status='Failed'; Lines=@($Lines)
        }
        return $State
    }
    if ($sources.Count -eq 0) {
        return (& $failure @('No searchable drives were found. Connect the USB drive and try again.'))
    }
    Write-Host ''
    for ($index = 0; $index -lt $sources.Count; $index++) {
        $drive = $sources[$index]
        $kind = if ($drive.IsExternal) { 'USB/external' } else { 'internal' }
        Write-Host ('{0}. {1} [{2}] {3} {4}, {5:N1} GB' -f ($index + 1), $drive.Root, $kind,
            $drive.Label, $drive.FileSystem, ([double]$drive.SizeBytes / 1GB))
    }
    $selection = Read-Host 'Drive number to search (blank cancels)'
    $number = 0
    if ([string]::IsNullOrWhiteSpace($selection)) { return $State }
    if (-not [int]::TryParse($selection, [ref]$number) -or $number -lt 1 -or $number -gt $sources.Count) {
        return (& $failure @('That is not a listed drive number.'))
    }
    $searchRoot = [string]$sources[$number - 1].Root
    $folder = Read-Host 'Folder on that drive (blank searches the whole drive)'
    if (-not [string]::IsNullOrWhiteSpace($folder)) {
        $searchRoot = [IO.Path]::Combine($searchRoot, $folder.Trim().TrimStart('\', '/'))
    }
    Write-Host "[WORKING] Search $searchRoot recursively for matching drivers"
    $search = Recovery.Commands\Invoke-RecoveryCommand `
        -Name 'drivers.external.search' -Context $State.PlatformContext `
        -Parameters @{ SearchRoot = $searchRoot }
    if ($search.Status -ne 'Succeeded') {
        return (& $failure @($search.Errors | ForEach-Object { '{0} {1}' -f $_.Message, $_.TechnicalDetails }))
    }
    $data = $search.Data
    if ([string]$data.Status -eq 'NothingToDo') {
        return (& $failure @('No recovery-relevant device currently has a missing driver (problem code 28).'))
    }
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(('Scanned {0} INF files under {1}' -f $data.InfFilesScanned, $searchRoot))
    foreach ($target in @($data.DeviceTargets)) {
        $forTarget = @($data.Matches | Where-Object {
                [string]::Equals([string]$_.TargetInstanceId, [string]$target.InstanceId, [StringComparison]::OrdinalIgnoreCase)
            })
        $name = [string]$target.FriendlyName
        if ([string]::IsNullOrWhiteSpace($name)) { $name = [string]$target.InstanceId }
        $best = if ($forTarget.Count -gt 0) { ' best: ' + (Split-Path -Leaf (Split-Path -Parent $forTarget[0].Path)) + '\' + (Split-Path -Leaf $forTarget[0].Path) + ' (' + $forTarget[0].MatchKind + ')' } else { '' }
        $lines.Add(('{0}: {1} - {2} candidate(s){3}' -f $target.Category, $name, $forTarget.Count, $best))
    }
    foreach ($warning in @($data.Warnings)) { $lines.Add("[WARN] $warning") }
    if ([int]$data.MatchCount -eq 0) {
        $lines.Add('No matching driver was found on this drive.')
        return (& $failure $lines.ToArray())
    }
    $State.CurrentViewModel = [pscustomobject][ordered]@{
        PageId='drivers'; Title='Drivers From External Drive'; Status='Succeeded'; Lines=$lines.ToArray()
    }
    foreach ($line in $lines) { Write-Host $line }
    $go = Read-Host 'Load the best matching drivers from this drive and verify each device? (y/N)'
    if ($go -notmatch '^(?i)y(?:es)?$') { return $State }
    return Invoke-RecoveryTuiAutomaticDriverRecovery -State $State -SearchRoot $searchRoot
}

function Invoke-RecoveryTuiDriverLoad {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $State.RenderInitialized = $false
    $State.CurrentPageId = 'drivers'
    $networkingProperty = $State.PlatformContext.PSObject.Properties['Networking']
    $networking = if ($null -eq $networkingProperty) { $null } else {
        $networkingProperty.Value
    }
    $candidateProperty = if ($null -eq $networking) { $null } else {
        $networking.PSObject.Properties['HardwareCandidates']
    }
    [object[]]$hardwareCandidates = @(if ($null -ne $candidateProperty) {
            @($candidateProperty.Value) | Where-Object { $null -ne $_ }
        })
    $hardwareIds = @(
        $hardwareCandidates |
            Where-Object {
                [string]($_ | Select-Object -ExpandProperty Likelihood -ErrorAction SilentlyContinue) -eq 'LikelyNetworkAdapter' -and
                [string]($_ | Select-Object -ExpandProperty ProblemCode -ErrorAction SilentlyContinue) -eq '28'
            } |
            ForEach-Object { @($_.HardwareIds) } |
            Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } |
            Select-Object -Unique
    )
    $driverPath = $null
    if ($hardwareCandidates.Length -gt 0) {
        Write-Host '[WORKING] Search offline Windows Driver Stores'
        $offline = Recovery.Commands\Invoke-RecoveryCommand `
            -Name 'drivers.offline.discover' `
            -Context $State.PlatformContext `
            -Parameters @{ HardwareCandidate = $hardwareCandidates }
        $matchProperty = if ($offline.Status -eq 'Succeeded' -and
                $null -ne $offline.Data) {
            $offline.Data.PSObject.Properties['Matches']
        }
        else { $null }
        $matches = @()
        if ($null -ne $matchProperty) {
            $matches = @($matchProperty.Value)
        }
        if ($matches.Count -gt 0) {
            Write-Host ''
            Write-Host 'Compatible Windows-system NIC drivers (recommended first):'
            for ($index = 0; $index -lt $matches.Count; $index++) {
                Write-Host ('{0}. [{1}] {2}' -f ($index + 1),
                    $matches[$index].MatchKind, $matches[$index].Path)
            }
            Write-Host 'E. External INF/folder   Q. Cancel'
            $selection = Read-Host 'Driver (Enter accepts recommendation)'
            if ([string]::IsNullOrWhiteSpace($selection)) {
                $driverPath = [string]$matches[0].Path
            }
            elseif ($selection -match '^(?i)q$') { return $State }
            elseif ($selection -match '^(?i)e$') {
                $driverPath = Read-Host `
                    'External INF file or directory (blank cancels)'
            }
            else {
                $number = 0
                if ([int]::TryParse($selection, [ref]$number) -and
                        $number -ge 1 -and $number -le $matches.Count) {
                    $driverPath = [string]$matches[$number - 1].Path
                }
                else { $driverPath = $selection }
            }
        }
        else {
            Write-Host '[WARN] No compatible Windows-system NIC driver found; use external media fallback.'
        }
    }
    if ([string]::IsNullOrWhiteSpace($driverPath)) {
        $driverPath = Read-Host `
            'External INF file or directory containing INF files (blank cancels)'
    }
    if ([string]::IsNullOrWhiteSpace($driverPath)) { return $State }
    $simulationParameters = @{ Path = $driverPath }
    if ($hardwareIds.Count -gt 0) {
        $simulationParameters.HardwareId = $hardwareIds
        Write-Host '[WORKING] Search selected DriverStore path'
    }
    $simulation = Recovery.Commands\Invoke-RecoveryCommand `
        -Name 'drivers.load.simulate' `
        -Context $State.PlatformContext `
        -Parameters $simulationParameters
    if ($simulation.Status -ne 'Succeeded') {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'drivers'; Title = 'Load / Inventory Drivers'; Status = 'Failed'
            Lines = @($simulation.Errors | ForEach-Object {
                    '{0}: {1} {2}' -f $_.Code, $_.Message, $_.TechnicalDetails
                })
        }
        return $State
    }
    $planParameters = $simulation.Data.PSObject.Properties['Parameters']
    $candidateSource = if ($null -ne $planParameters) {
        @($planParameters.Value.InfFiles)
    }
    else {
        @($simulation.Data.PlannedMutations | ForEach-Object {
                [pscustomobject]@{ Path=$_.Target; MatchedHardwareIds=@() }
            })
    }
    $candidatePlans = @($candidateSource | Sort-Object `
            @{ Expression = { if (@($_.MatchedHardwareIds).Count) { 0 } else { 1 } } },
            Path)
    $progress = New-Object System.Collections.Generic.List[string]
    $progress.Add('[OK] Candidates: ' + $candidatePlans.Count)
    Write-Host ('[OK] Candidates: {0}' -f $candidatePlans.Count)
    $attempts = New-Object System.Collections.Generic.List[object]
    $successfulRecovery = $null
    foreach ($candidate in $candidatePlans) {
        $leaf = Split-Path -Leaf ([string]$candidate.Path)
        Write-Host "[WORKING] Load $leaf"
        $candidateSimulation = Recovery.Commands\Invoke-RecoveryCommand `
            -Name 'drivers.load.simulate' `
            -Context $State.PlatformContext `
            -Parameters @{ Path=[string]$candidate.Path; HardwareId=$hardwareIds }
        if ($candidateSimulation.Status -ne 'Succeeded') {
            $progress.Add("[FAIL] CandidatePlanFailed: $leaf")
            continue
        }
        $result = Recovery.Commands\Invoke-RecoveryCommand `
            -Name 'drivers.load.execute' `
            -Context $State.PlatformContext `
            -Parameters @{ Plan = $candidateSimulation.Data }
        if ($result.Status -notin @('Succeeded', 'SucceededWithWarnings') -or
                [int]$result.Data.SucceededCount -lt 1) {
            $progress.Add("[FAIL] DriverPackageLoadFailed: $leaf")
            $attempts.Add([pscustomobject]@{ Path=$candidate.Path; Load=$result; Recovery=$null })
            continue
        }
        $progress.Add("[OK] Driver package loaded: $leaf")
        Write-Host '[OK] Driver package loaded'
        Write-Host '[WORKING] PnP refresh'
        Write-Host '[WORKING] Verify device'
        $recoveryParameters = @{
            DriverLoadResult = $result.Data
            ConnectivityTarget = '1.1.1.1'
            DnsName = 'www.microsoft.com'
        }
        $wifiDiscovery = Recovery.Commands\Invoke-RecoveryCommand `
            -Name 'network.wifi.discover' -Context $State.PlatformContext
        $wirelessProperty = if ($wifiDiscovery.Status -eq 'Succeeded' -and
                $null -ne $wifiDiscovery.Data) {
            $wifiDiscovery.Data.PSObject.Properties['IsWireless']
        }
        else { $null }
        $isWireless = $null -ne $wirelessProperty -and [bool]$wirelessProperty.Value
        $availableProperty = if ($wifiDiscovery.Status -eq 'Succeeded' -and
                $null -ne $wifiDiscovery.Data) {
            $wifiDiscovery.Data.PSObject.Properties['Available']
        }
        else { $null }
        $wifiAvailable = $null -ne $availableProperty -and [bool]$availableProperty.Value
        if ($isWireless -and $wifiAvailable) {
            $networksProperty = $wifiDiscovery.Data.PSObject.Properties['Networks']
            $wifiNetworks = @(if ($null -ne $networksProperty) {
                    @($networksProperty.Value)
                })
            Write-Host ''
            Write-Host 'Visible Wi-Fi networks (a hidden SSID may be typed directly):'
            for ($index = 0; $index -lt $wifiNetworks.Count; $index++) {
                Write-Host ('{0}. {1}' -f ($index + 1), $wifiNetworks[$index])
            }
            $wifiSelection = Read-Host `
                'Wi-Fi number or SSID (blank skips association)'
            if (-not [string]::IsNullOrWhiteSpace($wifiSelection)) {
                $wifiNumber = 0
                $wifiSsid = if ([int]::TryParse($wifiSelection,
                        [ref]$wifiNumber) -and $wifiNumber -ge 1 -and
                        $wifiNumber -le $wifiNetworks.Count) {
                    [string]$wifiNetworks[$wifiNumber - 1]
                }
                else { $wifiSelection }
                $recoveryParameters.WifiSsid = $wifiSsid
                $recoveryParameters.WifiPassphrase = Read-Host `
                    'Wi-Fi passphrase (blank for open network)' -AsSecureString
            }
        }
        elseif ($isWireless) {
            Write-Host 'Wireless NIC detected, but this WinPE runtime has no supported WLAN association capability; use wired Ethernet.'
        }
        $recovery = Recovery.Commands\Invoke-RecoveryCommand `
            -Name 'network.recover' `
            -Context $State.PlatformContext `
            -Parameters $recoveryParameters
        $attempts.Add([pscustomobject]@{ Path=$candidate.Path; Load=$result; Recovery=$recovery })
        if ($null -ne $recovery.Data -and [bool]$recovery.Data.DeviceFunctional) {
            $successfulRecovery = $recovery
            break
        }
        $deviceName = if ($null -ne $recovery.Data) { $recovery.Data.Device }
            else { 'Unknown network device' }
        $pnpCode = if ($null -ne $recovery.Data) { $recovery.Data.PnPCode }
            else { 'Unknown' }
        $progress.Add('[FAIL] DRIVER_LOADED_DEVICE_FAILED')
        $progress.Add("Device: $deviceName")
        $progress.Add("PnPCode: $pnpCode")
        $progress.Add('Result: DriverInitializationFailed')
        $progress.Add('Action: TryNextCompatibleCandidate')
    }

    if ($null -eq $successfulRecovery) {
        $lastAttempt = @($attempts | Select-Object -Last 1)
        $lastData = if ($lastAttempt.Count -eq 1 -and
                $null -ne $lastAttempt[0].Recovery) {
            $lastAttempt[0].Recovery.Data
        }
        else { $null }
        $finalCode = if ($null -ne $lastData) { $lastData.PnPCode } else { 'Unknown' }
        $deviceName = if ($null -ne $lastData) { $lastData.Device }
            else { 'Unknown network device' }
        $progress.Add('[FAIL] NETWORK_RECOVERY_FAILED')
        $progress.Add("Device: $deviceName")
        $progress.Add("CandidatesAttempted: $($attempts.Count)")
        $progress.Add("FinalPnPCode: $finalCode")
        $progress.Add('EvidenceRecorded: true')
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId='drivers'; Title='Network Driver Recovery'; Status='Failed'
            Lines=$progress.ToArray()
        }
        $State.LastOperationResult = [pscustomobject]@{
            Name='LastRecovery'; Status='FAIL'
            Detail="DriverInitialization PnPCode=$finalCode"
        }
        return $State
    }

    $data = $successfulRecovery.Data
    $State.PlatformContext | Add-Member -NotePropertyName Networking `
        -NotePropertyValue $data.AfterInventory -Force
    $State.NetworkConnectivity = $data.Connectivity
    $State.PlatformContext | Add-Member -NotePropertyName NetworkConnectivity `
        -NotePropertyValue $data.Connectivity -Force
    if ($null -ne $data.Time) {
        $State.PlatformContext | Add-Member -NotePropertyName Time `
            -NotePropertyValue $data.Time -Force
    }
    $State.NextConnectivityRefreshAtUtc = [DateTime]::UtcNow
    $adapter = @($data.AfterInventory.Adapters | Select-Object -First 1)
    $driverVersion = if ($adapter.Count) { $adapter[0].DriverVersion } else { 'Unknown' }
    $progress.Add('[OK] NETWORK_ADAPTER_RECOVERED')
    $progress.Add("Device: $($data.Device)")
    $progress.Add("DriverVersion: $driverVersion")
    $progress.Add('DeviceFunctional: true')
    $progress.Add('[OK] Driver initialized')
    $progress.Add('[OK] Adapter operational')
    $progress.Add("[OK] DHCP: $($data.Connectivity.PrimaryIPv4)")
    $progress.Add("[OK] Gateway: $($data.Connectivity.DefaultGateway)")
    $progress.Add("$(if ($data.Connectivity.ExternalConnectivity) {'[OK]'} else {'[WARN]'}) ExternalConnectivity")
    $progress.Add("$(if ($data.Connectivity.DnsResolution) {'[OK]'} else {'[WARN]'}) DNS")
    $progress.Add("$(if ($data.Connectivity.State -eq 'INTERNET') {'[OK]'} else {'[WARN]'}) Internet")
    $State.CurrentViewModel = [pscustomobject][ordered]@{
        PageId='drivers'; Title='Network Driver Recovery'; Status='Succeeded'
        Lines=$progress.ToArray()
    }
    $State.LastOperationResult = [pscustomobject]@{
        Name='LastRecovery'; Status='OK'
        Detail="$($data.Device) NET=$($data.Connectivity.State)"
    }
    return $State
}

function Invoke-RecoveryTuiAnalyticsDump {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $State.RenderInitialized = $false
    $destinations = Recovery.Commands\Invoke-RecoveryCommand `
        -Name 'analytics.destinations' `
        -Context $State.PlatformContext
    if ($destinations.Status -ne 'Succeeded') {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'analytics'; Title = 'Dump Analytics'; Status = 'Failed'
            Lines = @($destinations.Errors | ForEach-Object { $_.Message })
        }
        return $State
    }
    $candidates = @($destinations.Data.Candidates)
    $directory = $null
    if ($candidates.Count -eq 1) {
        $directory = [string]$candidates[0].SuggestedDirectory
    }
    else {
        Write-Host ''
        for ($index = 0; $index -lt $candidates.Count; $index++) {
            Write-Host ('{0}. {1}' -f ($index + 1),
                $candidates[$index].SuggestedDirectory)
        }
        Write-Host 'M. Manual Path (or type a path directly)   Q. Cancel'
        $selection = Read-Host 'Destination'
        if ([string]$selection -match '^(?i)q$' -or
                [string]::IsNullOrWhiteSpace([string]$selection)) {
            return $State
        }
        if ([string]$selection -match '^(?i)m$') {
            $selection = Read-Host "Manual path [$($State.LastManualAnalyticsPath)]"
            if ([string]::IsNullOrWhiteSpace($selection)) {
                $selection = $State.LastManualAnalyticsPath
            }
            if ([string]::IsNullOrWhiteSpace($selection)) { return $State }
        }

        $selectedIndex = 0
        $directory = if ([int]::TryParse($selection, [ref]$selectedIndex) -and
                $selectedIndex -ge 1 -and $selectedIndex -le $candidates.Count) {
            [string]$candidates[$selectedIndex - 1].SuggestedDirectory
        }
        else {
            $State.LastManualAnalyticsPath = $selection
            $selection
        }
    }

    $result = Recovery.Commands\Invoke-RecoveryCommand `
        -Name 'analytics.dump' `
        -Context $State.PlatformContext `
        -Parameters @{ EvidenceDirectory = $directory }
    $State.CurrentViewModel = if ($result.Status -in @('Succeeded', 'SucceededWithWarnings')) {
        [pscustomobject][ordered]@{
            PageId = 'analytics'
            Title = 'Dump Analytics'
            Status = [string]$result.Status
            Lines = @(
                '[OK] AnalyticsSaved'
                "Path: $($result.Data.Evidence.JsonPath)"
                "Text: $($result.Data.Evidence.TextPath)"
                "Discovery JSON: $($result.Data.Evidence.DiscoveryJsonPath)"
            )
        }
    }
    else {
        [pscustomobject][ordered]@{
            PageId = 'analytics'
            Title = 'Dump Analytics'
            Status = 'Failed'
            Lines = @($result.Errors | ForEach-Object { $_.Message })
        }
    }
    if ($result.Status -in @('Succeeded', 'SucceededWithWarnings')) {
        $State.LastOperationResult = [pscustomobject]@{
            Name='AnalyticsSaved'; Status='OK'
            Detail=[string]$result.Data.Evidence.JsonPath
        }
    }
    else {
        $State.LastOperationResult = [pscustomobject]@{
            Name='AnalyticsSaved'; Status='FAIL'; Detail='Dump failed'
        }
    }
    return $State
}
