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

function Invoke-RecoveryTuiDeploymentPlan {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $page = @($State.Pages | Where-Object Id -eq 'deploy')[0]
    $State.CurrentPageId = 'deploy'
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
            PageId = 'deploy'; Title = $page.Title; Status = 'Cancelled'
            Lines = @('Deployment planning was cancelled. No plan was created or executed.')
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
            PageId = 'deploy'; Title = $page.Title; Status = 'Failed'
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

    $values = [ordered]@{}
    foreach ($field in @(
            [pscustomobject]@{ Name='ImageSetId'; Prompt='Generalized Image Set UUID (blank to cancel)' }
            [pscustomobject]@{ Name='ImageIndex'; Prompt='Image index (positive whole number)' }
            [pscustomobject]@{ Name='RepositoryDiskStableId'; Prompt='Repository disk stable identity' }
            [pscustomobject]@{ Name='RepositoryPartitionStableId'; Prompt='Repository partition stable identity' }
            [pscustomobject]@{ Name='TargetDiskStableId'; Prompt='Target GPT disk stable identity' }
            [pscustomobject]@{ Name='TargetWindowsPartitionStableId'; Prompt='Target Windows partition stable identity' }
            [pscustomobject]@{ Name='TargetWindowsRoot'; Prompt='Target Windows partition root path' }
            [pscustomobject]@{ Name='TargetSystemPartitionStableId'; Prompt='Target EFI system partition stable identity' }
            [pscustomobject]@{ Name='TargetSystemRoot'; Prompt='Target EFI system partition root path' }
        )) {
        $value = [string](Read-Host $field.Prompt)
        if ([string]::IsNullOrWhiteSpace($value)) {
            $State.CurrentViewModel = [pscustomobject][ordered]@{
                PageId = 'deploy'; Title = $page.Title; Status = 'Cancelled'
                Lines = @('Deployment planning was cancelled. No plan was created or executed.')
            }
            return $State
        }
        $values[$field.Name] = $value.Trim()
    }

    [Guid]$imageSetId = [Guid]::Empty
    [int]$imageIndex = 0
    if (-not [Guid]::TryParse([string]$values.ImageSetId,
            [ref]$imageSetId) -or $imageSetId -eq [Guid]::Empty -or
            -not [int]::TryParse([string]$values.ImageIndex,
                [ref]$imageIndex) -or $imageIndex -lt 1) {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'deploy'; Title = $page.Title; Status = 'Failed'
            Lines = @('Image Set identity must be a non-empty UUID and image index must be a positive whole number.')
        }
        return $State
    }
    $selectedImages = @($catalogResult.Data.Entries | Where-Object {
            [string]$_.ImageSetId -ieq $imageSetId.ToString()
        })
    if ($selectedImages.Count -ne 1 -or
            [string]$selectedImages[0].State -ne 'Available' -or
            [string]$selectedImages[0].CaptureType -ne
                'GeneralizedDeployment') {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'deploy'; Title = $page.Title; Status = 'Failed'
            Lines = @('The selected Image Set is not one available GeneralizedDeployment entry in the current catalog.')
        }
        return $State
    }

    try {
        $inventoryResult = Recovery.Commands\Invoke-RecoveryCommand `
            -Name 'storage.inventory' `
            -Context $State.PlatformContext
    }
    catch {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'deploy'; Title = $page.Title; Status = 'Failed'
            Lines = @('Fresh storage inventory could not be started.',
                $_.Exception.Message)
        }
        return $State
    }
    if ([string]$inventoryResult.Status -ne 'Succeeded') {
        $State.CurrentViewModel = Get-RecoveryTuiViewModel `
            -Page $page -CommandResult $inventoryResult
        return $State
    }

    $repositoryDisks = @($inventoryResult.Data.Disks | Where-Object {
            [string]$_.StableId -ieq `
                [string]$values.RepositoryDiskStableId
        })
    $repositoryPartitions = @($inventoryResult.Data.Partitions |
        Where-Object {
            [string]$_.StableId -ieq `
                [string]$values.RepositoryPartitionStableId
        })
    $targetDisks = @($inventoryResult.Data.Disks | Where-Object {
            [string]$_.StableId -ieq [string]$values.TargetDiskStableId
        })
    $windowsPartitions = @($inventoryResult.Data.Partitions | Where-Object {
            [string]$_.StableId -ieq `
                [string]$values.TargetWindowsPartitionStableId
        })
    $systemPartitions = @($inventoryResult.Data.Partitions | Where-Object {
            [string]$_.StableId -ieq `
                [string]$values.TargetSystemPartitionStableId
        })
    $selectionIsValid = $repositoryDisks.Count -eq 1 -and
        $repositoryPartitions.Count -eq 1 -and
        $targetDisks.Count -eq 1 -and
        $windowsPartitions.Count -eq 1 -and
        $systemPartitions.Count -eq 1 -and
        $repositoryPartitions[0].DiskNumber -eq
            $repositoryDisks[0].DiskNumber -and
        [string]$targetDisks[0].PartitionStyle -eq 'GPT' -and
        $windowsPartitions[0].DiskNumber -eq $targetDisks[0].DiskNumber -and
        $systemPartitions[0].DiskNumber -eq $targetDisks[0].DiskNumber -and
        [string]$systemPartitions[0].PartitionRole -eq 'EfiSystem' -and
        (Get-RecoveryTuiPropertyValue $targetDisks[0] `
            'AddressableForMutation' $false) -eq $true -and
        (Get-RecoveryTuiPropertyValue $targetDisks[0] `
            'IsBoot' $true) -ne $true -and
        (Get-RecoveryTuiPropertyValue $targetDisks[0] `
            'IsSystem' $true) -ne $true -and
        (Get-RecoveryTuiPropertyValue $targetDisks[0] `
            'IsOffline' $true) -ne $true -and
        (Get-RecoveryTuiPropertyValue $targetDisks[0] `
            'IsReadOnly' $true) -ne $true -and
        (Get-RecoveryTuiPropertyValue $windowsPartitions[0] `
            'AddressableForMutation' $false) -eq $true -and
        (Get-RecoveryTuiPropertyValue $windowsPartitions[0] `
            'IsBoot' $true) -ne $true -and
        (Get-RecoveryTuiPropertyValue $windowsPartitions[0] `
            'IsSystem' $true) -ne $true -and
        (Get-RecoveryTuiPropertyValue $systemPartitions[0] `
            'AddressableForMutation' $false) -eq $true -and
        (Get-RecoveryTuiPropertyValue $systemPartitions[0] `
            'IsBoot' $true) -ne $true -and
        (Get-RecoveryTuiPropertyValue $systemPartitions[0] `
            'IsSystem' $true) -ne $true -and
        [UInt64]$targetDisks[0].SizeBytes -gt 0 -and
        [UInt64]$windowsPartitions[0].SizeBytes -gt 0
    if (-not $selectionIsValid) {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'deploy'; Title = $page.Title; Status = 'Failed'
            Lines = @(
                'The repository and target pairing could not be bound to fresh storage inventory.'
                'Review Storage Inventory and enter exact stable identities for one repository partition and one GPT target with Windows and EFI system partitions.'
            )
        }
        return $State
    }

    $acknowledgement = [string](Read-Host `
        'If replacing existing Windows, type ACKNOWLEDGE WINDOWS REPLACEMENT; otherwise press Enter')
    $acknowledgeReplacement = $false
    if ($acknowledgement -ceq 'ACKNOWLEDGE WINDOWS REPLACEMENT') {
        $acknowledgeReplacement = $true
    }
    elseif (-not [string]::IsNullOrWhiteSpace($acknowledgement)) {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'deploy'; Title = $page.Title; Status = 'Cancelled'
            Lines = @('Deployment planning was cancelled. No replacement acknowledgement or plan was created.')
        }
        return $State
    }

    $targetLayoutSnapshot = [pscustomobject][ordered]@{
        DiskStableId = $values.TargetDiskStableId
        PartitionStyle = [string]$targetDisks[0].PartitionStyle
        BootMode = 'UEFI'
        Partitions = @(
            [pscustomobject][ordered]@{
                Role = 'Windows'
                PartitionStableId = $values.TargetWindowsPartitionStableId
            }
            [pscustomobject][ordered]@{
                Role = 'System'
                PartitionStableId = $values.TargetSystemPartitionStableId
            }
        )
    }
    try {
        $planResult = Recovery.Commands\Invoke-RecoveryCommand `
            -Name 'deployment.simulate' `
            -Context $State.PlatformContext `
            -Parameters @{
                RepositoryId = $catalogResult.Data.RepositoryId
                RepositoryPath = $catalogResult.Data.RepositoryPath
                RepositoryDiskStableId = $values.RepositoryDiskStableId
                RepositoryPartitionStableId = `
                    $values.RepositoryPartitionStableId
                ImageSetId = $imageSetId
                ImageIndex = $imageIndex
                TargetDiskStableId = $values.TargetDiskStableId
                TargetWindowsPartitionStableId = `
                    $values.TargetWindowsPartitionStableId
                TargetWindowsRoot = $values.TargetWindowsRoot
                TargetSystemPartitionStableId = `
                    $values.TargetSystemPartitionStableId
                TargetSystemRoot = $values.TargetSystemRoot
                TargetDiskSizeBytes = [UInt64]$targetDisks[0].SizeBytes
                TargetWindowsPartitionSizeBytes = `
                    [UInt64]$windowsPartitions[0].SizeBytes
                TargetLayoutSnapshot = $targetLayoutSnapshot
                ProviderId = 'microsoft.dism'
                AcknowledgeExistingWindowsReplacement = `
                    $acknowledgeReplacement
            }
    }
    catch {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'deploy'; Title = $page.Title; Status = 'Failed'
            Lines = @('Deployment planning could not be started.',
                $_.Exception.Message)
        }
        return $State
    }
    $State.CurrentViewModel = Get-RecoveryTuiViewModel `
        -Page $page -CommandResult $planResult
    return $State
}

function Invoke-RecoveryTuiBootRepairPlan {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $page = @($State.Pages | Where-Object Id -eq 'boot-repair')[0]
    $State.CurrentPageId = 'boot-repair'
    $values = [ordered]@{}
    foreach ($field in @(
            [pscustomobject]@{ Name='DiskStableId'; Prompt='GPT disk stable identity (blank to cancel)' }
            [pscustomobject]@{ Name='WindowsPartitionStableId'; Prompt='Windows partition stable identity (not a drive letter)' }
            [pscustomobject]@{ Name='WindowsRoot'; Prompt='Offline Windows root path' }
            [pscustomobject]@{ Name='SystemPartitionStableId'; Prompt='EFI system partition stable identity (not a drive letter)' }
            [pscustomobject]@{ Name='SystemRoot'; Prompt='EFI system partition root path' }
        )) {
        $value = [string](Read-Host $field.Prompt)
        if ([string]::IsNullOrWhiteSpace($value)) {
            $State.CurrentViewModel = [pscustomobject][ordered]@{
                PageId = 'boot-repair'; Title = $page.Title; Status = 'Cancelled'
                Lines = @('Boot-repair diagnosis was cancelled. No plan was created or executed.')
            }
            return $State
        }
        $values[$field.Name] = $value.Trim()
    }

    try {
        $inventoryResult = Recovery.Commands\Invoke-RecoveryCommand `
            -Name 'storage.inventory' `
            -Context $State.PlatformContext
    }
    catch {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'boot-repair'; Title = $page.Title; Status = 'Failed'
            Lines = @('Fresh storage inventory could not be started.',
                $_.Exception.Message)
        }
        return $State
    }
    if ([string]$inventoryResult.Status -ne 'Succeeded') {
        $State.CurrentViewModel = Get-RecoveryTuiViewModel `
            -Page $page -CommandResult $inventoryResult
        return $State
    }
    $matchingDisks = @($inventoryResult.Data.Disks | Where-Object {
            [string]$_.StableId -ieq [string]$values.DiskStableId
        })
    $windowsPartitions = @($inventoryResult.Data.Partitions | Where-Object {
            [string]$_.StableId -ieq `
                [string]$values.WindowsPartitionStableId
        })
    $systemPartitions = @($inventoryResult.Data.Partitions | Where-Object {
            [string]$_.StableId -ieq `
                [string]$values.SystemPartitionStableId
        })
    $selectionIsValid = $matchingDisks.Count -eq 1 -and
        $windowsPartitions.Count -eq 1 -and
        $systemPartitions.Count -eq 1 -and
        [string]$matchingDisks[0].PartitionStyle -eq 'GPT' -and
        $windowsPartitions[0].DiskNumber -eq $matchingDisks[0].DiskNumber -and
        $systemPartitions[0].DiskNumber -eq $matchingDisks[0].DiskNumber -and
        [string]$systemPartitions[0].PartitionRole -eq 'EfiSystem'
    if (-not $selectionIsValid) {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'boot-repair'; Title = $page.Title; Status = 'Failed'
            Lines = @(
                'The selected boot pairing was not found in fresh storage inventory as one GPT disk with distinct Windows and EFI system partitions.'
                'Review Storage Inventory and enter the exact stable identities; disk numbers and drive letters are not identities.'
            )
        }
        return $State
    }

    $layoutSnapshot = [pscustomobject][ordered]@{
        DiskStableId = $values.DiskStableId
        PartitionStyle = [string]$matchingDisks[0].PartitionStyle
        BootMode = 'UEFI'
        Partitions = @(
            [pscustomobject][ordered]@{
                Role = 'Windows'
                PartitionStableId = $values.WindowsPartitionStableId
            }
            [pscustomobject][ordered]@{
                Role = 'System'
                PartitionStableId = $values.SystemPartitionStableId
            }
        )
    }
    try {
        $diagnosisResult = Recovery.Commands\Invoke-RecoveryCommand `
            -Name 'boot-repair.diagnose' `
            -Context $State.PlatformContext `
            -Parameters @{
                DiskStableId = $values.DiskStableId
                WindowsPartitionStableId = $values.WindowsPartitionStableId
                WindowsRoot = $values.WindowsRoot
                SystemPartitionStableId = $values.SystemPartitionStableId
                SystemRoot = $values.SystemRoot
                LayoutSnapshot = $layoutSnapshot
            }
    }
    catch {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'boot-repair'; Title = $page.Title; Status = 'Failed'
            Lines = @('Boot-repair diagnosis could not be started.',
                $_.Exception.Message)
        }
        return $State
    }
    if ([string]$diagnosisResult.Status -ne 'Succeeded' -or
            [string]$diagnosisResult.Data.State -ne 'Repairable') {
        $State.CurrentViewModel = Get-RecoveryTuiViewModel `
            -Page $page -CommandResult $diagnosisResult
        return $State
    }

    $acknowledgeReplacement = $false
    if ([bool]$diagnosisResult.Data.Evidence.BcdStorePresent) {
        $acknowledgement = [string](Read-Host `
            'Type ACKNOWLEDGE BCD REPLACEMENT to simulate a repair plan')
        if ($acknowledgement -cne 'ACKNOWLEDGE BCD REPLACEMENT') {
            $State.CurrentViewModel = [pscustomobject][ordered]@{
                PageId = 'boot-repair'; Title = $page.Title; Status = 'Cancelled'
                Lines = @('Boot-repair planning was cancelled. The existing BCD store was not acknowledged and no plan was created or executed.')
            }
            return $State
        }
        $acknowledgeReplacement = $true
    }

    try {
        $planResult = Recovery.Commands\Invoke-RecoveryCommand `
            -Name 'boot-repair.simulate' `
            -Context $State.PlatformContext `
            -Parameters @{
                Diagnosis = $diagnosisResult.Data
                ProviderId = 'microsoft.bcdboot'
                AcknowledgeBootConfigurationReplacement = `
                    $acknowledgeReplacement
            }
    }
    catch {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'boot-repair'; Title = $page.Title; Status = 'Failed'
            Lines = @('Boot-repair planning could not be started.',
                $_.Exception.Message)
        }
        return $State
    }
    $State.CurrentViewModel = Get-RecoveryTuiViewModel `
        -Page $page -CommandResult $planResult
    return $State
}

function Invoke-RecoveryTuiLayoutPlan {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $page = @($State.Pages | Where-Object Id -eq 'layout')[0]
    $State.CurrentPageId = 'layout'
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
            PageId = 'layout'; Title = $page.Title; Status = 'Cancelled'
            Lines = @('Layout planning was cancelled. No plan was created or executed.')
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
            PageId = 'layout'; Title = $page.Title; Status = 'Failed'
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

    $enteredImageSetId = [string](Read-Host `
        'Image Set UUID containing a SemanticDisk layout (blank to cancel)')
    $targetDiskStableId = [string](Read-Host `
        'Target disk stable identity (not a disk number; blank to cancel)')
    if ([string]::IsNullOrWhiteSpace($enteredImageSetId) -or
            [string]::IsNullOrWhiteSpace($targetDiskStableId)) {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'layout'; Title = $page.Title; Status = 'Cancelled'
            Lines = @('Layout planning was cancelled. No plan was created or executed.')
        }
        return $State
    }
    [Guid]$imageSetId = [Guid]::Empty
    if (-not [Guid]::TryParse($enteredImageSetId.Trim(),
            [ref]$imageSetId) -or $imageSetId -eq [Guid]::Empty) {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'layout'; Title = $page.Title; Status = 'Failed'
            Lines = @('Image Set identity must be a non-empty UUID.')
        }
        return $State
    }
    $selectedImages = @($catalogResult.Data.Entries | Where-Object {
            [string]$_.ImageSetId -ieq $imageSetId.ToString()
        })
    if ($selectedImages.Count -ne 1 -or
            [string]$selectedImages[0].State -ne 'Available') {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'layout'; Title = $page.Title; Status = 'Failed'
            Lines = @('The selected Image Set is not one available entry in the current catalog.')
        }
        return $State
    }

    try {
        $layoutResult = Recovery.Commands\Invoke-RecoveryCommand `
            -Name 'images.layout' `
            -Context $State.PlatformContext `
            -Parameters @{
                RepositoryPath = $catalogResult.Data.RepositoryPath
                ImageSetId = $imageSetId
            }
    }
    catch {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'layout'; Title = $page.Title; Status = 'Failed'
            Lines = @('Image Set layout retrieval could not be started.',
                $_.Exception.Message)
        }
        return $State
    }
    if ([string]$layoutResult.Status -ne 'Succeeded') {
        $State.CurrentViewModel = Get-RecoveryTuiViewModel `
            -Page $page -CommandResult $layoutResult
        return $State
    }

    try {
        $inventoryResult = Recovery.Commands\Invoke-RecoveryCommand `
            -Name 'storage.inventory' `
            -Context $State.PlatformContext
    }
    catch {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'layout'; Title = $page.Title; Status = 'Failed'
            Lines = @('Fresh storage inventory could not be started.',
                $_.Exception.Message)
        }
        return $State
    }
    if ([string]$inventoryResult.Status -ne 'Succeeded') {
        $State.CurrentViewModel = Get-RecoveryTuiViewModel `
            -Page $page -CommandResult $inventoryResult
        return $State
    }
    $targetDisks = @($inventoryResult.Data.Disks | Where-Object {
            [string]$_.StableId -ieq $targetDiskStableId.Trim()
        })
    $targetIsSafe = $targetDisks.Count -eq 1 -and
        (Get-RecoveryTuiPropertyValue $targetDisks[0] `
            'AddressableForMutation' $false) -eq $true -and
        (Get-RecoveryTuiPropertyValue $targetDisks[0] `
            'IsBoot' $null) -is [bool] -and
        (Get-RecoveryTuiPropertyValue $targetDisks[0] `
            'IsBoot' $true) -ne $true -and
        (Get-RecoveryTuiPropertyValue $targetDisks[0] `
            'IsSystem' $null) -is [bool] -and
        (Get-RecoveryTuiPropertyValue $targetDisks[0] `
            'IsSystem' $true) -ne $true -and
        (Get-RecoveryTuiPropertyValue $targetDisks[0] `
            'IsReadOnly' $null) -is [bool] -and
        (Get-RecoveryTuiPropertyValue $targetDisks[0] `
            'IsReadOnly' $true) -ne $true -and
        (Get-RecoveryTuiPropertyValue $targetDisks[0] `
            'IsOffline' $null) -is [bool] -and
        (Get-RecoveryTuiPropertyValue $targetDisks[0] `
            'IsOffline' $true) -ne $true
    if (-not $targetIsSafe) {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'layout'; Title = $page.Title; Status = 'Failed'
            Lines = @(
                'The selected disk is absent, ambiguous, unaddressable, or unsafe in fresh storage inventory.'
                'Boot, system, read-only, offline, and unknown-state disks cannot be planned for reconstruction.'
            )
        }
        return $State
    }

    $targetDisk = $targetDisks[0]
    $targetSnapshot = [pscustomobject][ordered]@{
        StableId = [string]$targetDisk.StableId
        SizeBytes = [UInt64]$targetDisk.SizeBytes
        PartitionStyle = [string]$targetDisk.PartitionStyle
        IsBoot = [bool]$targetDisk.IsBoot
        IsSystem = [bool]$targetDisk.IsSystem
        IsReadOnly = [bool]$targetDisk.IsReadOnly
        IsOffline = [bool]$targetDisk.IsOffline
        Partitions = @($inventoryResult.Data.Partitions | Where-Object {
                $_.DiskNumber -eq $targetDisk.DiskNumber
            } | ForEach-Object {
                [pscustomobject][ordered]@{
                    StableId = [string]$_.StableId
                    OffsetBytes = [UInt64]$_.OffsetBytes
                    SizeBytes = [UInt64]$_.SizeBytes
                    Type = [string]$_.Type
                }
            })
    }
    try {
        $planResult = Recovery.Commands\Invoke-RecoveryCommand `
            -Name 'layout.simulate' `
            -Context $State.PlatformContext `
            -Parameters @{
                TargetDiskStableId = $targetDiskStableId.Trim()
                TargetDiskSnapshot = $targetSnapshot
                ImageSetId = $imageSetId
                DesiredLayout = $layoutResult.Data
                ProviderId = 'microsoft.storage'
            }
    }
    catch {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'layout'; Title = $page.Title; Status = 'Failed'
            Lines = @('Layout planning could not be started.',
                $_.Exception.Message)
        }
        return $State
    }
    $State.CurrentViewModel = Get-RecoveryTuiViewModel `
        -Page $page -CommandResult $planResult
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
