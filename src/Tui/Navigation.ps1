function Move-RecoveryTuiSelection {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [Parameter(Mandatory)][ValidateSet(-1, 1)][int]$Direction
    )

    $count = @($State.Pages).Count
    $State.SelectedIndex = ($State.SelectedIndex + $Direction + $count) % $count
    return $State
}

function Set-RecoveryTuiPage {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$PageId
    )

    if (@($State.Pages | Where-Object Id -eq $PageId).Count -ne 1) {
        throw "Unknown TUI page: $PageId"
    }
    $State.CurrentPageId = $PageId
    return Update-RecoveryTuiViewModel -State $State
}

function Invoke-RecoveryTuiAction {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [Parameter(Mandatory)][ValidateSet('Up', 'Down', 'Open', 'Home', 'Quit')]
        [string]$Action
    )

    switch ($Action) {
        'Up' { return Move-RecoveryTuiSelection -State $State -Direction -1 }
        'Down' { return Move-RecoveryTuiSelection -State $State -Direction 1 }
        'Open' {
            $page = @($State.Pages)[$State.SelectedIndex]
            if ($page.Id -eq 'time') { return Invoke-RecoveryTuiTimeMenu -State $State }
            if ($page.Id -eq 'analytics') { return Invoke-RecoveryTuiAnalyticsDump -State $State }
            if ($page.Id -eq 'drivers') { return Invoke-RecoveryTuiAutomaticDriverRecovery -State $State }
            if ($page.Id -eq 'images') { return Invoke-RecoveryTuiImageCatalog -State $State }
            if ($page.Id -eq 'capture') { return Invoke-RecoveryTuiCapturePlan -State $State }
            if ($page.Id -eq 'restore') { return Invoke-RecoveryTuiRestorePlan -State $State }
            if ($page.Id -eq 'deploy') { return Invoke-RecoveryTuiDeploymentPlan -State $State }
            if ($page.Id -eq 'boot-repair') { return Invoke-RecoveryTuiBootRepairPlan -State $State }
            if ($page.Id -eq 'layout') { return Invoke-RecoveryTuiLayoutPlan -State $State }
            return Set-RecoveryTuiPage -State $State -PageId $page.Id
        }
        'Home' { return Set-RecoveryTuiPage -State $State -PageId 'home' }
        'Quit' {
            $State.ExitAction = 'Shutdown'
            $State.IsRunning = $false
            return $State
        }
    }
}
