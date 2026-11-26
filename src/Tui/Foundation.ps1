function Test-PrimeTuiFoundation {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$PlatformContext,
        [ValidateRange(40, 240)][int]$Width = 78
    )

    # Exercise the same state factory and renderer used by Start-PrimeTui,
    # without opening a page, clearing the console, or reading keyboard input.
    $state = New-PrimeTuiState -PlatformContext $PlatformContext
    $screen = @(Format-PrimeTuiScreen -State $state -Width $Width)
    $requiredPageIds = @('home', 'storage', 'network', 'drivers', 'diagnostics',
        'providers', 'images', 'capture', 'deploy', 'boot-repair',
        'tools', 'command-prompt', 'analytics')
    $actualPageIds = @($state.Pages | ForEach-Object { [string]$_.Id })
    $missingPageIds = @($requiredPageIds | Where-Object {
            $actualPageIds -notcontains $_
        })

    if ($missingPageIds.Count -gt 0) {
        throw ('TUI state initialization omitted required page(s): {0}.' -f
            ($missingPageIds -join ', '))
    }
    if ($state.SelectedIndex -lt 0 -or $state.SelectedIndex -ge $state.Pages.Count) {
        throw "TUI state initialization produced an invalid selection index: $($state.SelectedIndex)."
    }
    if ($screen.Count -eq 0) {
        throw 'The production TUI renderer returned no output.'
    }
    if ($screen[0].Length -ne $Width -or $screen[0] -notmatch '^\+-+\+$') {
        throw ('The production TUI renderer returned an invalid top border at width {0}: {1}' -f
            $Width, [string]$screen[0])
    }

    return [pscustomobject][ordered]@{
        Initialized = $true
        PageCount = $state.Pages.Count
        PageIds = $actualPageIds
        RenderedLineCount = $screen.Count
        RenderWidth = $Width
    }
}
