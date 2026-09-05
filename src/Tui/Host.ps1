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
