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

function Invoke-RecoveryTuiCapturePlan {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $page = @($State.Pages | Where-Object Id -eq 'capture')[0]
    $State.CurrentPageId = 'capture'
    $values = [ordered]@{}
    foreach ($field in @(
            [pscustomobject]@{ Name='SourceRoot'; Prompt='Offline Windows root (blank to cancel)' }
            [pscustomobject]@{ Name='SourcePartitionStableId'; Prompt='Source partition stable identity (not a drive letter)' }
            [pscustomobject]@{ Name='SourceDiskStableId'; Prompt='Source disk stable identity (not a disk number)' }
            [pscustomobject]@{ Name='SourceSizeBytes'; Prompt='Source partition size in bytes' }
        )) {
        $value = [string](Read-Host $field.Prompt)
        if ([string]::IsNullOrWhiteSpace($value)) {
            $State.CurrentViewModel = [pscustomobject][ordered]@{
                PageId = 'capture'; Title = $page.Title; Status = 'Cancelled'
                Lines = @('Capture planning was cancelled. No plan was created or executed.')
            }
            return $State
        }
        $values[$field.Name] = $value.Trim()
    }

    [UInt64]$sourceSizeBytes = 0
    if (-not [UInt64]::TryParse(
            [string]$values.SourceSizeBytes,
            [ref]$sourceSizeBytes
        ) -or $sourceSizeBytes -eq 0) {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'capture'; Title = $page.Title; Status = 'Failed'
            Lines = @('Source partition size must be a positive whole number of bytes.')
        }
        return $State
    }

    $previousPath = [string]$State.LastImageRepositoryPath
    $repositoryPrompt = if ([string]::IsNullOrWhiteSpace($previousPath)) {
        'Image repository path (blank to cancel)'
    }
    else { "Image repository path [$previousPath] (blank reuses it)" }
    $enteredRepository = [string](Read-Host $repositoryPrompt)
    $repositoryPath = if ([string]::IsNullOrWhiteSpace($enteredRepository)) {
        $previousPath
    }
    else { $enteredRepository.Trim() }
    if ([string]::IsNullOrWhiteSpace($repositoryPath)) {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'capture'; Title = $page.Title; Status = 'Cancelled'
            Lines = @('Capture planning was cancelled. No plan was created or executed.')
        }
        return $State
    }

    try {
        $catalogResult = Recovery.Commands\Invoke-RecoveryCommand `
            -Name 'images.catalog' `
            -Context $State.PlatformContext `
            -Parameters @{ RepositoryPath = $repositoryPath }
    }
    catch {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'capture'; Title = $page.Title; Status = 'Failed'
            Lines = @('Repository validation could not be started.',
                $_.Exception.Message)
        }
        return $State
    }
    if ([string]$catalogResult.Status -ne 'Succeeded') {
        $State.CurrentViewModel = Get-RecoveryTuiViewModel `
            -Page $page -CommandResult $catalogResult
        return $State
    }
    $State.LastImageRepositoryPath = $repositoryPath

    foreach ($field in @(
            [pscustomobject]@{ Name='DestinationDiskStableId'; Prompt='Repository disk stable identity (not a disk number)' }
            [pscustomobject]@{ Name='DestinationPartitionStableId'; Prompt='Repository partition stable identity (not a drive letter)' }
            [pscustomobject]@{ Name='FriendlyName'; Prompt='Image Set friendly name' }
        )) {
        $value = [string](Read-Host $field.Prompt)
        if ([string]::IsNullOrWhiteSpace($value)) {
            $State.CurrentViewModel = [pscustomobject][ordered]@{
                PageId = 'capture'; Title = $page.Title; Status = 'Cancelled'
                Lines = @('Capture planning was cancelled. No plan was created or executed.')
            }
            return $State
        }
        $values[$field.Name] = $value.Trim()
    }

    $parameters = @{
        CaptureType = 'WindowsVolumeCapture'
        SourceRoot = $values.SourceRoot
        SourcePartitionStableId = $values.SourcePartitionStableId
        SourceDiskStableId = $values.SourceDiskStableId
        DestinationDiskStableId = $values.DestinationDiskStableId
        DestinationPartitionStableId = $values.DestinationPartitionStableId
        SourceSizeBytes = $sourceSizeBytes
        RepositoryId = $catalogResult.Data.RepositoryId
        RepositoryPath = $catalogResult.Data.RepositoryPath
        ProviderId = 'microsoft.dism'
        FriendlyName = $values.FriendlyName
        Compression = 'Balanced'
    }
    try {
        $result = Recovery.Commands\Invoke-RecoveryCommand `
            -Name 'capture.simulate' `
            -Context $State.PlatformContext `
            -Parameters $parameters
    }
    catch {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'capture'; Title = $page.Title; Status = 'Failed'
            Lines = @('Capture planning could not be started.',
                $_.Exception.Message)
        }
        return $State
    }
    $State.CurrentViewModel = Get-RecoveryTuiViewModel `
        -Page $page `
        -CommandResult $result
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
