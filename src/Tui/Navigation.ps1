function Move-RecoveryTuiSelection {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [Parameter(Mandatory)][ValidateSet(-1, 1)][int]$Direction
    )

    $count = @(Get-RecoveryTuiMenuItems -State $State).Count
    $State.SelectedIndex = ($State.SelectedIndex + $Direction + $count) % $count
    return $State
}

function Get-RecoveryTuiCachedViewModel {
    <#
    .SYNOPSIS
    Returns the cached read-only view for a page while it is younger than the
    page's CacheSeconds lifetime; otherwise $null.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [Parameter(Mandatory)][object]$Page
    )

    $lifetime = [int](Get-RecoveryTuiPropertyValue $Page 'CacheSeconds' 0)
    if ($lifetime -le 0) { return $null }
    $cache = Get-RecoveryTuiPropertyValue $State 'PageCache'
    if ($null -eq $cache -or -not $cache.ContainsKey([string]$Page.Id)) {
        return $null
    }
    $entry = $cache[[string]$Page.Id]
    if (([DateTime]::UtcNow - $entry.LoadedAtUtc).TotalSeconds -gt $lifetime) {
        return $null
    }
    return $entry
}

function Clear-RecoveryTuiPageCache {
    <#
    .SYNOPSIS
    Drops every cached read-only view. Called after any interactive workflow,
    because it may have changed the state those views describe.
    #>
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $cache = Get-RecoveryTuiPropertyValue $State 'PageCache'
    if ($null -ne $cache) { $cache.Clear() }
    return $State
}

function Set-RecoveryTuiPage {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$PageId,
        [switch]$Force
    )

    if (@($State.Pages | Where-Object Id -eq $PageId).Count -ne 1) {
        throw "Unknown TUI page: $PageId"
    }
    $State.CurrentPageId = $PageId
    return Update-RecoveryTuiViewModel -State $State -Force:$Force
}

function Invoke-RecoveryTuiAction {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [Parameter(Mandatory)]
        [ValidateSet('Up', 'Down', 'Open', 'Home', 'Refresh', 'Quit', 'Details')]
        [string]$Action
    )

    switch ($Action) {
        'Details' { Show-RecoveryTuiDetails -State $State; return $State }
        'Up' { return Move-RecoveryTuiSelection -State $State -Direction -1 }
        'Down' { return Move-RecoveryTuiSelection -State $State -Direction 1 }
        'Open' {
            $page = Get-RecoveryTuiSelectedItem -State $State
            if ($page.Kind -eq 'Menu') {
                return Open-RecoveryTuiMenu -State $State -MenuId $page.Id
            }
            $workflows = @{
                time = 'Invoke-RecoveryTuiTimeMenu'
                analytics = 'Invoke-RecoveryTuiAnalyticsDump'
                drivers = 'Invoke-RecoveryTuiAutomaticDriverRecovery'
                images = 'Invoke-RecoveryTuiImageCatalog'
                capture = 'Invoke-RecoveryTuiCapturePlan'
                'capture-vhdx' = 'Invoke-RecoveryTuiVhdxCapture'
                restore = 'Invoke-RecoveryTuiRestorePlan'
                'restore-mrimg' = 'Invoke-RecoveryTuiMacriumRestore'
                'wipe-disk' = 'Invoke-RecoveryTuiDiskWipe'
                deploy = 'Invoke-RecoveryTuiDeploymentPlan'
                'boot-repair' = 'Invoke-RecoveryTuiBootRepairPlan'
                layout = 'Invoke-RecoveryTuiLayoutPlan'
                browser = 'Invoke-RecoveryTuiBrowser'
            }
            if ($workflows.ContainsKey([string]$page.Id)) {
                try { return & $workflows[[string]$page.Id] -State $State }
                finally {
                    # A workflow may have changed what the read-only pages show,
                    # and its prompts leave text below the frame: repaint clean.
                    [void](Clear-RecoveryTuiPageCache -State $State)
                    Set-RecoveryTuiStateValue $State 'RenderInitialized' $false
                }
            }
            return Set-RecoveryTuiPage -State $State -PageId $page.Id
        }
        'Home' {
            Set-RecoveryTuiStateValue $State 'MenuId' 'root'
            $State.SelectedIndex = 0
            # The first screen is just the menu: no status text underneath.
            # Platform Status stays available under System Information.
            $State.CurrentPageId = 'root'
            $State.CurrentViewModel = $null
            Set-RecoveryTuiStateValue $State 'LastLoad' $null
            return $State
        }
        'Refresh' {
            $current = @($State.Pages | Where-Object Id -eq $State.CurrentPageId)
            if ($current.Count -eq 1 -and
                    [int](Get-RecoveryTuiPropertyValue $current[0] 'CacheSeconds' 0) -gt 0) {
                return Set-RecoveryTuiPage -State $State -PageId $current[0].Id -Force
            }
            $State.LastMessage = 'Nothing to refresh on this screen.'
            return $State
        }
        'Quit' {
            $State.ExitAction = 'Shutdown'
            $State.IsRunning = $false
            return $State
        }
    }
}
