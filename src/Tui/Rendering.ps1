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
        [ValidateRange(40, 240)][int]$Width = 78
    )

    $innerWidth = $Width - 4
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('+' + ('-' * ($Width - 2)) + '+')
    $lines.Add('| ' + ('WinPE Recovery Platform'.PadRight($innerWidth)) + ' |')
    $lines.Add('+' + ('-' * ($Width - 2)) + '+')
    $lines.Add('')
    $lines.Add('Navigation')
    for ($index = 0; $index -lt $State.Pages.Count; $index++) {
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
        foreach ($contentLine in @($viewModel.Lines)) {
            $lines.Add((Limit-RecoveryTuiText `
                    -Text ([string]$contentLine) -Width $Width))
        }
    }
    $lines.Add('')
    $lines.Add('Up/Down: select  Enter: open  Esc: home  Q: quit')
    return $lines.ToArray()
}
