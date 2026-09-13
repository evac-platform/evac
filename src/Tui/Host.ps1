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
    foreach ($line in $Lines) {
        Write-Host ([string]$line).PadRight($Width)
    }
    $State.RenderedLineCount = $Lines.Count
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
        $key = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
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
            [void](Invoke-RecoveryTuiAction -State $state -Action Open)
        }
        elseif ($action -eq 'Open' -and $state.CurrentPageId -eq 'analytics' -and
                $state.Pages[$state.SelectedIndex].Id -eq 'analytics') {
            [void](Invoke-RecoveryTuiAnalyticsDump -State $state)
        }
        elseif ($action -eq 'Open' -and $state.CurrentPageId -eq 'drivers' -and
                $state.Pages[$state.SelectedIndex].Id -eq 'drivers') {
            [void](Invoke-RecoveryTuiAutomaticDriverRecovery -State $state)
        }
        elseif ($null -ne $action) {
            $state.NumberBuffer = ''
            $state.LastMessage = $null
            [void](Invoke-RecoveryTuiAction -State $state -Action $action)
        }
    }
    return $state
}

function Invoke-RecoveryTuiAutomaticDriverRecovery {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $State.RenderInitialized = $false
    $start = Read-Host 'Automatically find and load recovery-relevant drivers? (y/N)'
    if ($start -notmatch '^(?i)y(?:es)?$') { return $State }
    Write-Host 'Searching offline Windows for compatible drivers...'
    $result = Recovery.Commands\Invoke-RecoveryCommand `
        -Name 'drivers.auto.recover' -Context $State.PlatformContext
    if ($result.Status -eq 'Failed' -and $null -eq $result.Data) {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId='drivers'; Title='Automatic Driver Recovery'; Status='Failed'
            Lines=@($result.Errors | ForEach-Object { $_.Message })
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
            'Some targets remain unresolved. Use an explicit external INF fallback? (y/N)'
        if ($fallback -match '^(?i)y(?:es)?$') {
            return Invoke-RecoveryTuiDriverLoad -State $State
        }
    }
    $networkRecovered = @($result.Data.Devices | Where-Object {
            $_.State -eq 'Recovered' -and $_.Target.Category -eq 'Network'
        }).Count -gt 0
    if ($networkRecovered) {
        Write-Host 'Network device started; continuing network and trusted-time initialization...'
        $network = Recovery.Commands\Invoke-RecoveryCommand `
            -Name 'network.recover' -Context $State.PlatformContext `
            -Parameters @{
                DriverLoadResult=$result.Data
                ConnectivityTarget='1.1.1.1'
                DnsName='time.windows.com'
            }
        if ($network.Status -eq 'Succeeded') {
            $State.PlatformContext.Networking=$network.Data.AfterInventory
            if ($null -ne $network.Data.Time) {
                $State.PlatformContext.Time=$network.Data.Time
            }
            $lines.Add("Network usable: $($network.Data.AfterInventory.IsUsable)")
            $lines.Add("Timestamps trusted: $($network.Data.Time.TimestampsTrusted)")
        }
        else { $lines.Add('Driver started, but network initialization needs review.') }
    }
    $State.CurrentViewModel = [pscustomobject][ordered]@{
        PageId='drivers'; Title='Automatic Driver Recovery'
        Status=[string]$result.Status; Lines=$lines.ToArray()
    }
    return $State
}

function Invoke-RecoveryTuiDriverLoad {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $State.RenderInitialized = $false
    $networkingProperty = $State.PlatformContext.PSObject.Properties['Networking']
    $networking = if ($null -eq $networkingProperty) { $null } else {
        $networkingProperty.Value
    }
    $candidateProperty = if ($null -eq $networking) { $null } else {
        $networking.PSObject.Properties['HardwareCandidates']
    }
    $hardwareCandidates = @(if ($null -ne $candidateProperty) {
            @($candidateProperty.Value)
        })
    $hardwareIds = @(
        $hardwareCandidates |
            Where-Object {
                [string]$_.Likelihood -eq 'LikelyNetworkAdapter' -and
                [string]$_.ProblemCode -eq '28'
            } |
            ForEach-Object { @($_.HardwareIds) } |
            Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } |
            Select-Object -Unique
    )
    $driverPath = $null
    if ($hardwareCandidates.Count -gt 0) {
        Write-Host 'Searching offline Windows Driver Stores for compatible NIC drivers...'
        $offline = Recovery.Commands\Invoke-RecoveryCommand `
            -Name 'drivers.offline.discover' `
            -Context $State.PlatformContext `
            -Parameters @{ HardwareCandidate = $hardwareCandidates }
        $matchProperty = if ($offline.Status -eq 'Succeeded' -and
                $null -ne $offline.Data) {
            $offline.Data.PSObject.Properties['Matches']
        }
        else { $null }
        $matches = @(if ($null -ne $matchProperty) {
                @($matchProperty.Value)
            })
        if ($matches.Count -gt 0) {
            Write-Host ''
            Write-Host 'Compatible offline NIC drivers (recommended first):'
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
                else {
                    # A directly entered path remains supported for field recovery.
                    $driverPath = $selection
                }
            }
        }
        else {
            Write-Host 'No compatible offline NIC driver was found; external media is available as fallback.'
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
        Write-Host "Matching against $($hardwareIds.Count) likely missing-NIC hardware ID(s)."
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
    $challengeResult = Recovery.Commands\Invoke-RecoveryCommand `
        -Name 'operation.confirmation' `
        -Context $State.PlatformContext `
        -Parameters @{ Plan = $simulation.Data }
    if ($challengeResult.Status -ne 'Succeeded') {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'drivers'; Title = 'Load / Inventory Drivers'; Status = 'Failed'
            Lines = @($challengeResult.Errors | ForEach-Object { $_.Message })
        }
        return $State
    }
    Write-Host ''
    Write-Host "Planned INF files: $(@($simulation.Data.PlannedMutations).Count)"
    @($simulation.Data.PlannedMutations) | ForEach-Object {
        Write-Host ("  $($_.Target)")
    }
    Write-Host "Type exactly: $($challengeResult.Data.RequiredPhrase)"
    $confirmation = Read-Host 'Confirmation (blank cancels)'
    if ([string]::IsNullOrWhiteSpace($confirmation)) { return $State }
    $result = Recovery.Commands\Invoke-RecoveryCommand `
        -Name 'drivers.load.execute' `
        -Context $State.PlatformContext `
        -Parameters @{
            Plan = $simulation.Data
            Challenge = $challengeResult.Data
            ConfirmedPlanId = $simulation.Data.OperationId
            ConfirmationText = $confirmation
        }
    $resultLines = if ($result.Status -in @('Succeeded', 'SucceededWithWarnings')) {
        @(
            "Attempted: $($result.Data.AttemptedCount)"
            "Loaded: $($result.Data.SucceededCount)"
            "Failed: $($result.Data.FailedCount)"
            @($result.Data.Results | ForEach-Object {
                    '{0}: {1} (exit {2})' -f $_.Path,
                    $(if ($_.Succeeded) { 'Loaded' } else { 'Failed' }),
                    $_.ExitCode
                })
        )
    }
    else {
        @($result.Errors | ForEach-Object {
                '{0}: {1} {2}' -f $_.Code, $_.Message, $_.TechnicalDetails
            })
    }
    $State.CurrentViewModel = [pscustomobject][ordered]@{
        PageId = 'drivers'
        Title = 'Load / Inventory Drivers'
        Status = [string]$result.Status
        Lines = $resultLines
    }
    if ($result.Status -notin @('Succeeded', 'SucceededWithWarnings') -or
            [int]$result.Data.SucceededCount -lt 1) { return $State }

    $recover = Read-Host 'Run NIC rediscovery, DHCP, connectivity, and trusted time sync now? (y/N)'
    if ($recover -notmatch '^(?i)y(?:es)?$') { return $State }
    $wifiSsid = $null
    $wifiPassphrase = $null
    $wifiDiscovery = Recovery.Commands\Invoke-RecoveryCommand `
        -Name 'network.wifi.discover' -Context $State.PlatformContext
    $networkProperty = if ($wifiDiscovery.Status -eq 'Succeeded' -and
            $null -ne $wifiDiscovery.Data) {
        $wifiDiscovery.Data.PSObject.Properties['Networks']
    }
    else { $null }
    $wifiNetworks = @(if ($null -ne $networkProperty) {
            @($networkProperty.Value)
        })
    $wirelessProperty = if ($wifiDiscovery.Status -eq 'Succeeded' -and
            $null -ne $wifiDiscovery.Data) {
        $wifiDiscovery.Data.PSObject.Properties['IsWireless']
    }
    else { $null }
    $isWireless = $null -ne $wirelessProperty -and
        [bool]$wirelessProperty.Value
    $availableProperty = if ($wifiDiscovery.Status -eq 'Succeeded' -and
            $null -ne $wifiDiscovery.Data) {
        $wifiDiscovery.Data.PSObject.Properties['Available']
    }
    else { $null }
    $wifiAvailable = $null -ne $availableProperty -and
        [bool]$availableProperty.Value
    $networkNotes = @()
    if ($isWireless -and $wifiAvailable) {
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
            $wifiPassphrase = Read-Host `
                'Wi-Fi passphrase (blank for open network)' -AsSecureString
        }
    }
    elseif ($isWireless) {
        $networkNotes = @(
            'Wireless NIC detected, but this WinPE runtime has no supported WLAN association capability; use wired Ethernet.'
        )
        Write-Host $networkNotes[0]
    }
    $connectivityTarget = Read-Host 'Connectivity target (blank uses 1.1.1.1)'
    if ([string]::IsNullOrWhiteSpace($connectivityTarget)) {
        $connectivityTarget = '1.1.1.1'
    }
    $dnsName = Read-Host 'DNS/time target (blank uses time.windows.com)'
    if ([string]::IsNullOrWhiteSpace($dnsName)) { $dnsName = 'time.windows.com' }
    $recoveryParameters = @{
        DriverLoadResult = $result.Data
        ConnectivityTarget = $connectivityTarget
        DnsName = $dnsName
    }
    if (-not [string]::IsNullOrWhiteSpace($wifiSsid)) {
        $recoveryParameters.WifiSsid = $wifiSsid
        $recoveryParameters.WifiPassphrase = $wifiPassphrase
    }
    $recovery = Recovery.Commands\Invoke-RecoveryCommand `
        -Name 'network.recover' `
        -Context $State.PlatformContext `
        -Parameters $recoveryParameters
    if ($recovery.Status -eq 'Succeeded') {
        $after = $recovery.Data.AfterInventory
        $time = $recovery.Data.Time
        $State.PlatformContext.Networking = $after
        if ($null -ne $time) { $State.PlatformContext.Time = $time }
        $State.CurrentViewModel.Status = 'Succeeded'
        $usableProperty = $after.PSObject.Properties['IsUsable']
        $usableAdapterCount = if ($null -ne $usableProperty -and
                [bool]$usableProperty.Value) { @($after.Adapters).Count } else { 0 }
        $State.CurrentViewModel.Lines = @($resultLines) + @($networkNotes) + @(
            'NIC recovery sequence completed.'
            "Usable adapters after recovery: $usableAdapterCount"
            "DNS $dnsName`: $($recovery.Data.DnsTest.Succeeded)"
            "Connectivity $connectivityTarget`: $($recovery.Data.ConnectivityTest.Reachable)"
            "Timestamp confidence upgraded: $($recovery.Data.TimestampConfidenceUpgraded)"
        )
    }
    else {
        $State.CurrentViewModel.Status = 'Failed'
        $State.CurrentViewModel.Lines = @($resultLines) + @(
            $recovery.Errors | ForEach-Object {
                '{0}: {1} {2}' -f $_.Code, $_.Message, $_.TechnicalDetails
            })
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
    Write-Host ''
    for ($index = 0; $index -lt $candidates.Count; $index++) {
        Write-Host ('{0}. {1}' -f ($index + 1), $candidates[$index].SuggestedDirectory)
    }
    Write-Host 'M. Manual Path (or type a path directly)   Q. Cancel'
    $selection = Read-Host 'Destination (Enter selects the only destination, if present)'
    if ($selection -eq 'q') { return $State }
    if ([string]::IsNullOrWhiteSpace($selection)) {
        if ($candidates.Count -eq 1) { $selection = '1' }
        else { return $State }
    }
    if ($selection -eq 'm') {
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
                "JSON: $($result.Data.Evidence.JsonPath)"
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
    return $State
}
