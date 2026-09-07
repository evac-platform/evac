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
    }

    $virtualKeyProperty = $KeyInfo.PSObject.Properties['VirtualKeyCode']
    if ($null -ne $virtualKeyProperty) {
        switch ([int]$virtualKeyProperty.Value) {
            38 { return 'Up' }
            40 { return 'Down' }
            13 { return 'Open' }
            27 { return 'Home' }
            81 { return 'Quit' }
        }
    }

    $characterProperty = $KeyInfo.PSObject.Properties['Character']
    if ($null -eq $characterProperty) {
        $characterProperty = $KeyInfo.PSObject.Properties['KeyChar']
    }
    $character = if ($null -eq $characterProperty) { [char]0 } else {
        [char]$characterProperty.Value
    }
    if ($character -ge '1' -and $character -le '9') {
        return [string]$character
    }
    if ($character -eq '0') { return '10' }
    if ([char]::ToUpperInvariant($character) -eq 'Q') { return 'Quit' }
    return $null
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
        Clear-Host
        $screenWidth = 78
        $windowSize = $Host.UI.RawUI.PSObject.Properties['WindowSize']
        if ($null -ne $windowSize -and $null -ne $windowSize.Value) {
            $screenWidth = [Math]::Max(40, [Math]::Min(160, [int]$windowSize.Value.Width))
        }
        Format-RecoveryTuiScreen -State $state -Width $screenWidth |
            ForEach-Object { Write-Host $_ }
        $key = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
        $action = ConvertFrom-RecoveryTuiKey -KeyInfo $key
        if ($action -eq 'Open' -and $state.CurrentPageId -eq 'analytics' -and
                $state.Pages[$state.SelectedIndex].Id -eq 'analytics') {
            [void](Invoke-RecoveryTuiAnalyticsDump -State $state)
        }
        elseif ($action -eq 'Open' -and $state.CurrentPageId -eq 'drivers' -and
                $state.Pages[$state.SelectedIndex].Id -eq 'drivers') {
            [void](Invoke-RecoveryTuiDriverLoad -State $state)
        }
        elseif ($action -match '^\d+$') {
            $selected = [int]$action - 1
            if ($selected -lt $state.Pages.Count) {
                $state.SelectedIndex = $selected
                [void](Invoke-RecoveryTuiAction -State $state -Action Open)
            }
        }
        elseif ($null -ne $action) {
            [void](Invoke-RecoveryTuiAction -State $state -Action $action)
        }
    }
    Clear-Host
}

function Invoke-RecoveryTuiDriverLoad {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    Write-Host ''
    $directory = Read-Host 'Directory containing INF files (blank cancels)'
    if ([string]::IsNullOrWhiteSpace($directory)) { return $State }
    $simulation = Recovery.Commands\Invoke-RecoveryCommand `
        -Name 'drivers.load.simulate' `
        -Context $State.PlatformContext `
        -Parameters @{ DirectoryPath = $directory }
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
    $State.CurrentViewModel = [pscustomobject][ordered]@{
        PageId = 'drivers'
        Title = 'Load / Inventory Drivers'
        Status = [string]$result.Status
        Lines = if ($result.Status -in @('Succeeded', 'SucceededWithWarnings')) {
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
    }
    return $State
}

function Invoke-RecoveryTuiAnalyticsDump {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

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
    $selection = Read-Host 'Destination number or explicit external/UNC directory (blank cancels)'
    if ([string]::IsNullOrWhiteSpace($selection)) { return $State }

    $selectedIndex = 0
    $directory = if ([int]::TryParse($selection, [ref]$selectedIndex) -and
            $selectedIndex -ge 1 -and $selectedIndex -le $candidates.Count) {
        [string]$candidates[$selectedIndex - 1].SuggestedDirectory
    }
    else { $selection }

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
