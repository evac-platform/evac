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

function Start-RecoveryTuiConnectivityRefresh {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    if ($null -ne $State.ConnectivityRefresh) { return $State }
    $modulePath = Join-Path (Split-Path -Parent $PSScriptRoot) `
        'Networking/Recovery.Networking.psd1'
    $worker = [PowerShell]::Create()
    [void]$worker.AddScript({
            param($Path)
            Import-Module $Path -Force -ErrorAction Stop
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
    if ($null -ne $state.ConnectivityRefresh) {
        try { $state.ConnectivityRefresh.Worker.Stop() } catch {}
        $state.ConnectivityRefresh.Worker.Dispose()
        $state.ConnectivityRefresh = $null
    }
    return $state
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
    [object[]]$hardwareCandidates = if ($null -eq $candidateProperty) { @() } else {
        @($candidateProperty.Value)
    }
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
    if (@($hardwareCandidates).Count -gt 0) {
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
        $recovery = Recovery.Commands\Invoke-RecoveryCommand `
            -Name 'network.recover' `
            -Context $State.PlatformContext `
            -Parameters @{
                DriverLoadResult = $result.Data
                ConnectivityTarget = '1.1.1.1'
                DnsName = 'www.microsoft.com'
            }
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
