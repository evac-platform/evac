function Limit-RecoveryTuiText {
    param ([AllowNull()][string]$Text, [int]$Width)
    if ($null -eq $Text) { return '' }
    if ($Text.Length -le $Width) { return $Text }
    if ($Width -le 3) { return $Text.Substring(0, $Width) }
    return $Text.Substring(0, $Width - 3) + '...'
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
    $lines.Add('+' + ('-' * ($Width - 2)) + '+')
    $lines.Add('')
    $pageCount = @($State.Pages).Count
    $navigationRows = [Math]::Min($pageCount, [Math]::Max(4, $Height - 14))
    $navigationStart = [Math]::Max(0, $State.SelectedIndex -
        [Math]::Floor($navigationRows / 2))
    $navigationStart = [Math]::Min($navigationStart,
        [Math]::Max(0, $pageCount - $navigationRows))
    $navigationEnd = [Math]::Min($pageCount - 1,
        $navigationStart + $navigationRows - 1)
    $lines.Add(('Navigation ({0}-{1} of {2})' -f
            ($navigationStart + 1), ($navigationEnd + 1), $pageCount))
    for ($index = $navigationStart; $index -le $navigationEnd; $index++) {
        $marker = if ($index -eq $State.SelectedIndex) { '>' } else { ' ' }
        $lines.Add((Limit-RecoveryTuiText `
                -Text ('{0} {1,2}. {2}' -f $marker, ($index + 1), $State.Pages[$index].Title) `
                -Width $Width))
    }
    $lines.Add('')
    $viewModel = $State.CurrentViewModel
    if ($null -eq $viewModel) {
        $lines.Add('Select a destination and press Enter.')
    }
    else {
        $lines.Add((Limit-RecoveryTuiText -Text $viewModel.Title -Width $Width))
        $lines.Add((Limit-RecoveryTuiText `
                -Text ('Status: ' + $viewModel.Status) -Width $Width))
        $lines.Add('-' * $Width)
        $contentLines = @($viewModel.Lines)
        $contentCapacity = [Math]::Max(0, $Height - $lines.Count - 2)
        $visibleContentCount = [Math]::Min($contentLines.Count, $contentCapacity)
        if ($contentLines.Count -gt $contentCapacity -and $contentCapacity -gt 0) {
            $visibleContentCount = [Math]::Max(0, $contentCapacity - 1)
        }
        for ($contentIndex = 0; $contentIndex -lt $visibleContentCount; $contentIndex++) {
            $lines.Add((Limit-RecoveryTuiText `
                    -Text ([string]$contentLines[$contentIndex]) -Width $Width))
        }
        if ($contentLines.Count -gt $visibleContentCount -and
                $lines.Count -lt ($Height - 2)) {
            $lines.Add((Limit-RecoveryTuiText -Width $Width -Text `
                    ('... ({0} more line(s))' -f
                        ($contentLines.Count - $visibleContentCount))))
        }
    }
    while ($lines.Count -lt ($Height - 2)) { $lines.Add('') }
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
            "$numberHint | Up/Down | Enter open | Esc home | Q shutdown"))
    return $lines.ToArray()
}
