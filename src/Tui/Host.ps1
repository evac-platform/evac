function ConvertFrom-RecoveryTuiKey {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][ConsoleKeyInfo]$KeyInfo)

    switch ($KeyInfo.Key) {
        'UpArrow' { return 'Up' }
        'DownArrow' { return 'Down' }
        'Enter' { return 'Open' }
        'Escape' { return 'Home' }
        'Q' { return 'Quit' }
    }
    if ($KeyInfo.KeyChar -ge '1' -and $KeyInfo.KeyChar -le '9') {
        return [string]$KeyInfo.KeyChar
    }
    if ($KeyInfo.KeyChar -eq '0') { return '10' }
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
        Format-RecoveryTuiScreen -State $state | ForEach-Object { Write-Host $_ }
        $key = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
        $action = ConvertFrom-RecoveryTuiKey -KeyInfo $key
        if ($action -match '^\d+$') {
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
