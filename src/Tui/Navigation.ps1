function Move-PrimeTuiSelection {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [Parameter(Mandatory)][ValidateSet(-1, 1)][int]$Direction
    )

    $count = @(Get-PrimeTuiMenuItems -State $State).Count
    $State.SelectedIndex = ($State.SelectedIndex + $Direction + $count) % $count
    return $State
}

function Get-PrimeTuiCachedViewModel {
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

    $lifetime = [int](Get-PrimeTuiPropertyValue $Page 'CacheSeconds' 0)
    if ($lifetime -le 0) { return $null }
    $cache = Get-PrimeTuiPropertyValue $State 'PageCache'
    if ($null -eq $cache -or -not $cache.ContainsKey([string]$Page.Id)) {
        return $null
    }
    $entry = $cache[[string]$Page.Id]
    if (([DateTime]::UtcNow - $entry.LoadedAtUtc).TotalSeconds -gt $lifetime) {
        return $null
    }
    return $entry
}

function Clear-PrimeTuiPageCache {
    <#
    .SYNOPSIS
    Drops every cached read-only view. Called after any interactive workflow,
    because it may have changed the state those views describe.
    #>
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $cache = Get-PrimeTuiPropertyValue $State 'PageCache'
    if ($null -ne $cache) { $cache.Clear() }
    return $State
}

function Set-PrimeTuiPage {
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
    return Update-PrimeTuiViewModel -State $State -Force:$Force
}

function Invoke-PrimeTuiAction {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [Parameter(Mandatory)]
        [ValidateSet('Up', 'Down', 'Open', 'Home', 'Refresh', 'ScanDrives', 'Quit', 'Details')]
        [string]$Action
    )

    switch ($Action) {
        'Details' { Show-PrimeTuiDetails -State $State; return $State }
        'Up' { return Move-PrimeTuiSelection -State $State -Direction -1 }
        'Down' { return Move-PrimeTuiSelection -State $State -Direction 1 }
        'Open' {
            $page = Get-PrimeTuiSelectedItem -State $State
            if ($page.Kind -eq 'Menu') {
                return Open-PrimeTuiMenu -State $State -MenuId $page.Id
            }
            $workflows = @{
                time = 'Invoke-PrimeTuiTimeMenu'
                analytics = 'Invoke-PrimeTuiAnalyticsDump'
                drivers = 'Invoke-PrimeTuiAutomaticDriverRecovery'
                images = 'Invoke-PrimeTuiImageCatalog'
                capture = 'Invoke-PrimeTuiCapturePlan'
                'capture-vhdx' = 'Invoke-PrimeTuiVhdxCapture'
                restore = 'Invoke-PrimeTuiRestorePlan'
                'restore-mrimg' = 'Invoke-PrimeTuiMacriumRestore'
                'restore-vhdx' = 'Invoke-PrimeTuiVhdxRestore'
                'wipe-disk' = 'Invoke-PrimeTuiDiskWipe'
                deploy = 'Invoke-PrimeTuiDeploymentPlan'
                'boot-repair' = 'Invoke-PrimeTuiBootRepairPlan'
                layout = 'Invoke-PrimeTuiLayoutPlan'
                wifi = 'Invoke-PrimeTuiWifi'
                browser = 'Invoke-PrimeTuiBrowser'
                'browse-files' = 'Invoke-PrimeTuiBrowseFiles'
            }
            if ($workflows.ContainsKey([string]$page.Id)) {
                try { return & $workflows[[string]$page.Id] -State $State }
                finally {
                    # A workflow may have changed what the read-only pages show,
                    # and its prompts leave text below the frame: repaint clean.
                    [void](Clear-PrimeTuiPageCache -State $State)
                    Set-PrimeTuiStateValue $State 'RenderInitialized' $false
                }
            }
            return Set-PrimeTuiPage -State $State -PageId $page.Id
        }
        'Home' {
            Set-PrimeTuiStateValue $State 'MenuId' 'root'
            $State.SelectedIndex = 0
            # The first screen is just the menu: no status text underneath.
            # Platform Status stays available under System Information.
            $State.CurrentPageId = 'root'
            $State.CurrentViewModel = $null
            Set-PrimeTuiStateValue $State 'LastLoad' $null
            return $State
        }
        'ScanDrives' {
            if ((Get-PrimeTuiPropertyValue $State 'MenuId' 'root') -ne 'menu-deployment') { return $State }
            Start-PrimeTuiDriveScan -State $State
            return Open-PrimeTuiMenu -State $State -MenuId 'menu-deployment'
        }
        'Refresh' {
            if ((Get-PrimeTuiPropertyValue $State 'MenuId' 'root') -eq 'menu-deployment') {
                $State.LastMessage = 'Press S to rescan drives.'
                return $State
            }
            $current = @($State.Pages | Where-Object Id -eq $State.CurrentPageId)
            if ($current.Count -eq 1 -and
                    [int](Get-PrimeTuiPropertyValue $current[0] 'CacheSeconds' 0) -gt 0) {
                return Set-PrimeTuiPage -State $State -PageId $current[0].Id -Force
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
