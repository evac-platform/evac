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

function Invoke-RecoveryTuiImageCatalog {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $page = @($State.Pages | Where-Object Id -eq 'images')[0]
    $previousPath = [string]$State.LastImageRepositoryPath
    $prompt = if ([string]::IsNullOrWhiteSpace($previousPath)) {
        'Image repository path (blank to cancel)'
    }
    else {
        "Image repository path [$previousPath] (blank reuses it)"
    }
    $enteredPath = [string](Read-Host $prompt)
    $repositoryPath = if ([string]::IsNullOrWhiteSpace($enteredPath)) {
        $previousPath
    }
    else { $enteredPath.Trim() }

    $State.CurrentPageId = 'images'
    if ([string]::IsNullOrWhiteSpace($repositoryPath)) {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'images'
            Title = $page.Title
            Status = 'Cancelled'
            Lines = @('No repository was selected. No files were read or changed.')
        }
        return $State
    }

    $State.LastImageRepositoryPath = $repositoryPath
    try {
        $result = Recovery.Commands\Invoke-RecoveryCommand `
            -Name 'images.catalog' `
            -Context $State.PlatformContext `
            -Parameters @{ RepositoryPath = $repositoryPath }
        $State.CurrentViewModel = Get-RecoveryTuiViewModel `
            -Page $page `
            -CommandResult $result
    }
    catch {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'images'
            Title = $page.Title
            Status = 'Failed'
            Lines = @('The repository catalog could not be displayed.',
                $_.Exception.Message)
        }
    }
    return $State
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
