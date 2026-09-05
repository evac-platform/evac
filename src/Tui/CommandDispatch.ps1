function Invoke-RecoveryTuiPageCommand {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$Page,
        [Parameter(Mandatory)][object]$PlatformContext
    )

    if (-not $Page.Wired) {
        return $null
    }
    return Recovery.Commands\Invoke-RecoveryCommand `
        -Name $Page.Command `
        -Context $PlatformContext
}

function Update-RecoveryTuiViewModel {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $page = @($State.Pages | Where-Object Id -eq $State.CurrentPageId)
    if ($page.Count -ne 1) {
        throw "Unknown TUI page: $($State.CurrentPageId)"
    }
    try {
        $result = Invoke-RecoveryTuiPageCommand `
            -Page $page[0] `
            -PlatformContext $State.PlatformContext
        $State.CurrentViewModel = Get-RecoveryTuiViewModel `
            -Page $page[0] `
            -CommandResult $result
    }
    catch {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = $page[0].Id
            Title = $page[0].Title
            Status = 'Failed'
            Lines = @('The command could not be displayed.', $_.Exception.Message)
        }
    }
    return $State
}
