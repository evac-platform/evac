function Limit-RecoveryTuiText {
    param ([AllowNull()][string]$Text, [int]$Width)
    if ($null -eq $Text) { return '' }
    if ($Text.Length -le $Width) { return $Text }
    if ($Width -le 3) { return $Text.Substring(0, $Width) }
    return $Text.Substring(0, $Width - 3) + '...'
}

function Split-RecoveryTuiText {
    [CmdletBinding()]
    param([AllowNull()][AllowEmptyString()][string]$Text,
        [ValidateRange(1,240)][int]$Width)
    $rows=New-Object 'System.Collections.Generic.List[string]'
    foreach ($line in [regex]::Split(([string]$Text).Replace("`t",'    '), "\r\n|\n|\r")) {
        $remaining=$line
        while ($remaining.Length -gt $Width) {
            # Keep every character, including whitespace. Long paths/identifiers
            # are split at the width when no word boundary fits.
            $length=$Width
            $space=$remaining.LastIndexOf(' ', $Width-1, $Width)
            if ($space -gt 0) { $length=$space+1 }
            $rows.Add($remaining.Substring(0,$length))
            $remaining=$remaining.Substring($length)
        }
        $rows.Add($remaining)
    }
    return $rows.ToArray()
}

function Show-RecoveryTuiDetails {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$State,
        [ValidateRange(40,240)][int]$Width=78,
        [ValidateRange(16,200)][int]$Height=30)
    # Snapshot existing output only: viewing a failure must never refresh or
    # re-execute the operation. Use a separate pager so navigation cannot hide it.
    $text=New-Object 'System.Collections.Generic.List[string]'
    if ($null -ne $State.CurrentViewModel) {
        $text.Add([string]$State.CurrentViewModel.Title)
        $text.Add('Status: '+[string]$State.CurrentViewModel.Status)
        foreach ($line in @($State.CurrentViewModel.Lines)) { $text.Add([string]$line) }
    }
    if ($null -ne $State.LastOperationResult) {
        $result=$State.LastOperationResult
        $text.Add(('LAST: {0} [{1}] {2}' -f $result.Name,$result.Status,$result.Detail))
    }
    if (-not [string]::IsNullOrWhiteSpace([string]$State.LastMessage)) { $text.Add([string]$State.LastMessage) }
    if ($text.Count -eq 0) { $text.Add('No details are available yet.') }
    $rows=@(foreach ($line in $text) { Split-RecoveryTuiText -Text $line -Width $Width })
    $capacity=$Height-3
    $pages=[int][Math]::Ceiling($rows.Count/[double]$capacity)
    $page=0
    try {
        while ($true) {
            Clear-Host
            Write-Host ('Full details - page {0}/{1}' -f ($page+1),$pages)
            Write-Host ('-'*$Width)
            $start=$page*$capacity
            $end=[Math]::Min($rows.Count-1,$start+$capacity-1)
            Write-Host ([string]::Join("`n",[string[]]$rows[$start..$end]))
            $prompt=if ($page -lt $pages-1) { 'Enter next | P previous | Q close' } else { 'Enter close | P previous | Q close' }
            $answer=([string](Read-Host $prompt)).Trim()
            if ($answer -match '^(?i)q$') { break }
            if ($answer -match '^(?i)p$') { $page=[Math]::Max(0,$page-1); continue }
            if ($answer -eq '') {
                if ($page -ge $pages-1) { break }
                $page++
            }
        }
    }
    finally { Set-RecoveryTuiStateValue $State 'RenderInitialized' $false }
}

function Get-RecoveryTuiTimeZoneAbbreviation {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][DateTime]$LocalTime)

    $zone = [TimeZoneInfo]::Local
    $name = if ($zone.IsDaylightSavingTime($LocalTime)) {
        $zone.DaylightName
    }
    else { $zone.StandardName }
    $words = @([regex]::Matches([string]$name, '[A-Za-z]+') |
        ForEach-Object { $_.Value })
    if ($words.Count -gt 1) {
        return -join @($words | ForEach-Object {
                [char]::ToUpperInvariant($_[0])
            })
    }
    $offset = $zone.GetUtcOffset($LocalTime)
    return 'UTC{0}{1:00}:{2:00}' -f $(if ($offset.Ticks -lt 0) { '-' } else { '+' }),
        [Math]::Abs($offset.Hours), [Math]::Abs($offset.Minutes)
}

function Get-RecoveryTuiClockText {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [Nullable[DateTime]]$Now
    )

    # Minute resolution: the header (and the redraw it triggers) changes once
    # per minute instead of every second.
    $now = if ($null -ne $Now) { [DateTime]$Now } else { [DateTime]::Now }
    $trusted = $false
    $timeProperty = $State.PlatformContext.PSObject.Properties['Time']
    if ($null -ne $timeProperty -and $null -ne $timeProperty.Value) {
        $trustedProperty = $timeProperty.Value.PSObject.Properties['TimestampsTrusted']
        if ($null -ne $trustedProperty) { $trusted = [bool]$trustedProperty.Value }
    }
    $text = '{0} {1}' -f $now.ToString('h:mm tt'),
        (Get-RecoveryTuiTimeZoneAbbreviation -LocalTime $now)
    if (-not $trusted) { $text += ' [UNVERIFIED]' }
    return $text
}

function Get-RecoveryTuiNetworkText {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $connectivity = $State.NetworkConnectivity
    if ($null -eq $connectivity) { return 'NET: OFFLINE' }
    $parts = New-Object System.Collections.Generic.List[string]
    $parts.Add('NET: ' + [string]$connectivity.State)
    if (-not [string]::IsNullOrWhiteSpace([string]$connectivity.Transport)) {
        $parts.Add([string]$connectivity.Transport)
    }
    if (-not [string]::IsNullOrWhiteSpace([string]$connectivity.PrimaryIPv4)) {
        $parts.Add([string]$connectivity.PrimaryIPv4)
    }
    return $parts -join ' | '
}

function Format-RecoveryTuiStatusHeader {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State, [int]$Width)

    $network = Get-RecoveryTuiNetworkText -State $State
    $clock = Get-RecoveryTuiClockText -State $State
    if (($network.Length + $clock.Length + 2) -le $Width) {
        return $network + (' ' * ($Width - $network.Length - $clock.Length)) + $clock
    }
    return Limit-RecoveryTuiText -Text ("$network | $clock") -Width $Width
}

function Format-RecoveryTuiScreen {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [ValidateRange(40, 240)][int]$Width = 78,
        [ValidateRange(16, 200)][int]$Height = 40
    )

    $innerWidth = $Width - 4
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('+' + ('-' * ($Width - 2)) + '+')
    $lines.Add('| ' + ('WinPE Recovery Platform'.PadRight($innerWidth)) + ' |')
    $lines.Add('| ' + ((Format-RecoveryTuiStatusHeader `
                    -State $State -Width $innerWidth).PadRight($innerWidth)) + ' |')
    $lines.Add('+' + ('-' * ($Width - 2)) + '+')
    $lines.Add('')
    $menuItems = @(Get-RecoveryTuiMenuItems -State $State)
    $menuId = [string](Get-RecoveryTuiPropertyValue $State 'MenuId' 'root')
    $menuTitle = @(Get-RecoveryTuiMenuDefinitions | Where-Object Id -eq $menuId)[0].Title
    $pageCount = $menuItems.Count
    # Leave room for wrapped result text even in the smallest WinPE console.
    $navigationRows = [Math]::Min($pageCount, [Math]::Max(1, $Height - 17))
    $navigationStart = [Math]::Max(0, $State.SelectedIndex -
        [Math]::Floor($navigationRows / 2))
    $navigationStart = [Math]::Min($navigationStart,
        [Math]::Max(0, $pageCount - $navigationRows))
    $navigationEnd = [Math]::Min($pageCount - 1,
        $navigationStart + $navigationRows - 1)
    $lines.Add(('{0} ({1}-{2} of {3})' -f $menuTitle,
            ($navigationStart + 1), ($navigationEnd + 1), $pageCount))
    for ($index = $navigationStart; $index -le $navigationEnd; $index++) {
        $marker = if ($index -eq $State.SelectedIndex) { '>' } else { ' ' }
        $lines.Add((Limit-RecoveryTuiText `
                -Text ('{0} {1,2}. {2}' -f $marker, ($index + 1), $menuItems[$index].Title) `
                -Width $Width))
    }
    $lines.Add('')
    $viewModel = $State.CurrentViewModel
    if ($null -eq $viewModel) {
        $lines.Add('Select a destination and press Enter.')
    }
    else {
        $lines.Add((Limit-RecoveryTuiText -Text $viewModel.Title -Width $Width))
        $statusText = 'Status: ' + $viewModel.Status
        $load = Get-RecoveryTuiPropertyValue $State 'LastLoad'
        if ($null -ne $load -and [string]$load.PageId -eq [string]$viewModel.PageId) {
            if ($load.FromCache) {
                $age = [int][Math]::Max(0,
                    ([DateTime]::UtcNow - $load.LoadedAtUtc).TotalSeconds)
                $statusText += '  (cached {0}s ago - press R to refresh)' -f $age
            }
            else {
                $statusText += '  (loaded in {0:N1}s)' -f $load.Seconds
            }
        }
        $lines.Add((Limit-RecoveryTuiText -Text $statusText -Width $Width))
        $lines.Add('-' * $Width)
        $contentLines = @(foreach ($line in @($viewModel.Lines)) {
            Split-RecoveryTuiText -Text ([string]$line) -Width $Width
        })
        $contentCapacity = [Math]::Max(0, $Height - $lines.Count - 3)
        $visibleContentCount = [Math]::Min($contentLines.Count, $contentCapacity)
        if ($contentLines.Count -gt $contentCapacity -and $contentCapacity -gt 0) {
            $visibleContentCount = [Math]::Max(0, $contentCapacity - 1)
        }
        for ($contentIndex = 0; $contentIndex -lt $visibleContentCount; $contentIndex++) {
            $lines.Add((Limit-RecoveryTuiText `
                    -Text ([string]$contentLines[$contentIndex]) -Width $Width))
        }
        if ($contentLines.Count -gt $visibleContentCount -and
                $lines.Count -lt ($Height - 3)) {
            $lines.Add((Limit-RecoveryTuiText -Width $Width -Text `
                    ('... ({0} more line(s)) - D: full details' -f
                        ($contentLines.Count - $visibleContentCount))))
        }
    }
    while ($lines.Count -lt ($Height - 3)) { $lines.Add('') }
    $lastResult = if ($null -eq $State.LastOperationResult) { '' } else {
        $result = $State.LastOperationResult
        $lastText = 'LAST: {0} [{1}]' -f $result.Name, $result.Status
        if (-not [string]::IsNullOrWhiteSpace([string]$result.Detail)) {
            $lastText += ' ' + [string]$result.Detail
        }
        $lastText
    }
    $lines.Add((Limit-RecoveryTuiText -Text $lastResult -Width $Width))
    $message = if ([string]::IsNullOrWhiteSpace([string]$State.LastMessage)) {
        ''
    }
    else { [string]$State.LastMessage }
    $lines.Add((Limit-RecoveryTuiText -Text $message -Width $Width))
    $numberHint = if ([string]::IsNullOrWhiteSpace([string]$State.NumberBuffer)) {
        'Number+Enter'
    }
    else { "Option: $($State.NumberBuffer)_" }
    $lines.Add((Limit-RecoveryTuiText -Width $Width -Text `
            "D details | $numberHint | Up/Down | Enter select | R refresh | Esc main menu | Q shutdown"))
    return $lines.ToArray()
}
