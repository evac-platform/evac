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
            [void](Invoke-RecoveryTuiDriverLoad -State $state)
        }
        elseif ($null -ne $action) {
            $state.NumberBuffer = ''
            $state.LastMessage = $null
            [void](Invoke-RecoveryTuiAction -State $state -Action $action)
        }
    }
    return $state
}

function Invoke-RecoveryTuiDriverLoad {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $State.RenderInitialized = $false
    $driverPath = Read-Host 'INF file or directory containing INF files (blank cancels)'
    if ([string]::IsNullOrWhiteSpace($driverPath)) { return $State }
    $networkingProperty = $State.PlatformContext.PSObject.Properties['Networking']
    $networking = if ($null -eq $networkingProperty) { $null } else {
        $networkingProperty.Value
    }
    $candidateProperty = if ($null -eq $networking) { $null } else {
        $networking.PSObject.Properties['HardwareCandidates']
    }
    $hardwareCandidates = if ($null -eq $candidateProperty) { @() } else {
        @($candidateProperty.Value)
    }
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
    $connectivityTarget = Read-Host 'Connectivity target (blank uses 1.1.1.1)'
    if ([string]::IsNullOrWhiteSpace($connectivityTarget)) {
        $connectivityTarget = '1.1.1.1'
    }
    $dnsName = Read-Host 'DNS/time target (blank uses time.windows.com)'
    if ([string]::IsNullOrWhiteSpace($dnsName)) { $dnsName = 'time.windows.com' }
    $recovery = Recovery.Commands\Invoke-RecoveryCommand `
        -Name 'network.recover' `
        -Context $State.PlatformContext `
        -Parameters @{
            DriverLoadResult = $result.Data
            ConnectivityTarget = $connectivityTarget
            DnsName = $dnsName
        }
    if ($recovery.Status -eq 'Succeeded') {
        $after = $recovery.Data.AfterInventory
        $time = $recovery.Data.Time
        $State.PlatformContext.Networking = $after
        if ($null -ne $time) { $State.PlatformContext.Time = $time }
        $State.CurrentViewModel.Status = 'Succeeded'
        $State.CurrentViewModel.Lines = @($resultLines) + @(
            'NIC recovery sequence completed.'
            "Usable adapters after recovery: $(@($after.Adapters | Where-Object IsUsable).Count)"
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
