function Select-PrimeTuiRepository {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State, [switch]$Deployment)
    Write-Host 'Finding connected recovery image repositories...'
    $choices=@()
    try {
        $discovery = if ($Deployment) { Get-PrimeTuiDeploymentDiscoveryParameters -State $State }
        else { @{} }
        $result=Prime.Commands\Invoke-PrimeCommand -Name 'images.repositories' -Context $State.PlatformContext -Parameters $discovery
        if ($result.Status -ne 'Succeeded') { throw 'Automatic repository discovery failed.' }
        foreach($warning in @(Get-PrimeTuiPropertyValue $result.Data 'SearchWarnings' @())) { Write-Host $warning }
        $choices=@($result.Data.Repositories | Where-Object CanSelect -eq $true)
        foreach($entry in @($result.Data.Repositories | Where-Object CanSelect -ne $true)) {
            Write-Host ("Unavailable: {0} - {1} {2}" -f $entry.RepositoryPath,$entry.State,$entry.Reason)
        }
    } catch { Write-Host ($_.Exception.Message+' You can enter a repository path manually.') }
    for($i=0;$i -lt $choices.Count;$i++) {
        $entry=$choices[$i]
        Write-Host ('{0}. {1} - {2} (Disk {3}, Partition {4})' -f ($i+1),$entry.FriendlyName,$entry.RepositoryPath,$entry.DiskNumber,$entry.PartitionNumber)
    }
    if ($choices.Count -eq 0) { Write-Host 'No available repositories were found. Enter a path or cancel; repositories are not created automatically.' }
    $answer=([string](Read-Host 'Repository number, P for a path, or blank to cancel')).Trim()
    if ($answer -ieq 'P') { $answer=([string](Read-Host 'Repository path (blank to cancel)')).Trim() }
    if ([string]::IsNullOrWhiteSpace($answer)) {
        return [pscustomobject]@{RepositoryPath='';RepositoryId=$null;DiskStableId=$null;PartitionStableId=$null}
    }
    [int]$number=0
    if ([int]::TryParse($answer,[ref]$number)) {
        if ($number -lt 1 -or $number -gt $choices.Count) { throw 'Select a displayed repository number.' }
        return $choices[$number-1]
    }
    if ($answer -notmatch '^[A-Za-z]:[\\/]' -and -not [IO.Path]::IsPathRooted($answer)) { throw 'Select a displayed repository number or enter a full repository path.' }
    $matching=@($choices | Where-Object { [IO.Path]::GetFullPath($_.RepositoryPath).TrimEnd('\','/') -ieq [IO.Path]::GetFullPath($answer).TrimEnd('\','/') })
    if ($matching.Count -eq 1) { return $matching[0] }
    return [pscustomobject]@{RepositoryPath=$answer;RepositoryId=$null;DiskStableId=$null;PartitionStableId=$null}
}

function Invoke-PrimeTuiPageCommand {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$Page,
        [Parameter(Mandatory)][object]$PlatformContext
    )

    if (-not $Page.Wired) {
        return $null
    }
    return Prime.Commands\Invoke-PrimeCommand `
        -Name $Page.Command `
        -Context $PlatformContext
}

function Invoke-PrimeTuiImageCatalog {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $page = @($State.Pages | Where-Object Id -eq 'images')[0]
    try {
        $repositorySelection = Select-PrimeTuiRepository -State $State
        $repositoryPath = [string]$repositorySelection.RepositoryPath
    }
    catch {
        $State.CurrentPageId = 'images'
        $State.CurrentViewModel = [pscustomobject]@{
            PageId='images'; Title=$page.Title; Status='Failed'; Lines=@($_.Exception.Message)
        }
        return $State
    }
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
        $result = Prime.Commands\Invoke-PrimeCommand `
            -Name 'images.catalog' `
            -Context $State.PlatformContext `
            -Parameters @{ RepositoryPath = $repositoryPath }
        $State.CurrentViewModel = Get-PrimeTuiViewModel `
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

function Select-PrimeTuiWindowsInstallation {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $result = Prime.Commands\Invoke-PrimeCommand `
        -Name 'windows.installations' -Context $State.PlatformContext
    if ([string]$result.Status -ne 'Succeeded') {
        throw 'Windows discovery failed. Return to Storage Inventory and refresh before retrying.'
    }
    $data = $result.Data
    $environmentName = if ($data.IsWinPE) { 'Running recovery environment' }
        else { 'Running Windows environment' }
    Write-Host ("{0}: {1} (not selectable)" -f $environmentName, $data.RunningRoot)
    $choices = @($data.Installations | Where-Object CanSelect -eq $true)
    foreach ($entry in @($data.Installations | Where-Object CanSelect -ne $true)) {
        $reason = if ($entry.IsRunningEnvironment) { $environmentName }
            elseif (-not $entry.IsAccessible) { 'Locked or inaccessible; Windows presence may be unknown' }
            else { 'Identity or size unavailable' }
        Write-Host ("    {0} - {1} (not selectable)" -f $entry.RootPath, $reason)
    }
    for ($index = 0; $index -lt $choices.Count; $index++) {
        $entry = $choices[$index]
        Write-Host ('{0}. {1} Windows - Disk {2}, Partition {3}, {4}' -f
            ($index + 1), $entry.RootPath, $entry.DiskNumber, $entry.PartitionNumber,
            (Format-PrimeTuiByteSize $entry.SizeBytes))
    }
    if ($choices.Count -eq 0) {
        throw 'No accessible offline Windows installations with stable identities were found. Locked or unmounted volumes may need attention in Storage Inventory.'
    }
    $answer = [string](Read-Host 'Windows installation number (blank to cancel)')
    if ([string]::IsNullOrWhiteSpace($answer)) { return $null }
    [int]$number = 0
    if (-not [int]::TryParse($answer, [ref]$number) -or $number -lt 1 -or $number -gt $choices.Count) {
        throw 'Select a displayed Windows installation number.'
    }
    return [pscustomobject]@{ Installation = $choices[$number - 1]; Inventory = $data.Inventory }
}

function Invoke-PrimeTuiCapturePlan {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    try { return Invoke-PrimeTuiCapturePlanCore -State $State }
    finally {
        # Retain the displayed outcome, never execution plans or confirmations.
        if ($null -ne $State.PlatformContext) {
            $property = $State.PlatformContext.PSObject.Properties['CaptureHistory']
            $history = @(if ($null -ne $property) { @($property.Value) })
            $history += [pscustomobject]@{
                Status = [string]$State.CurrentViewModel.Status
                Lines = @(if ([string]$State.CurrentViewModel.Status -eq 'Failed') {
                    $State.CurrentViewModel.Lines | Select-Object -First 40
                })
            }
            $State.PlatformContext | Add-Member -NotePropertyName CaptureHistory `
                -NotePropertyValue @($history | Select-Object -Last 10) -Force
        }
    }
}

function Select-PrimeTuiCaptureCompression {
    Write-Host 'Capture priority:'
    Write-Host '1. Speed / testing - no compression, largest image (default)'
    Write-Host '2. Balanced - light compression'
    Write-Host '3. Smallest image - maximum compression, more CPU work'
    $choice = ([string](Read-Host 'Priority [1], 2 or 3; Q cancels')).Trim()
    switch ($choice) {
        '' { return 'Speed' }
        '1' { return 'Speed' }
        '2' { return 'Balanced' }
        '3' { return 'Maximum' }
        'q' { return $null }
        default { throw 'Select priority 1, 2 or 3, or Q to cancel.' }
    }
}

function Invoke-PrimeTuiCapturePlanCore {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $page = @($State.Pages | Where-Object Id -eq 'capture')[0]
    $State.CurrentPageId = 'capture'
    try { $selection = Select-PrimeTuiWindowsInstallation -State $State }
    catch {
        $State.CurrentViewModel = [pscustomobject]@{
            PageId='capture'; Title=$page.Title; Status='Failed'; Lines=@($_.Exception.Message)
        }
        return $State
    }
    if ($null -eq $selection) {
        $State.CurrentViewModel = [pscustomobject]@{
            PageId='capture'; Title=$page.Title; Status='Cancelled'
            Lines=@('Capture planning was cancelled. No plan was created or executed.')
        }
        return $State
    }
    $source = $selection.Installation
    $values = [ordered]@{
        SourceRoot = $source.RootPath
        SourcePartitionStableId = $source.PartitionStableId
        SourceDiskStableId = $source.DiskStableId
    }
    [UInt64]$sourceSizeBytes = $source.SizeBytes

    try {
        $repositorySelection = Select-PrimeTuiRepository -State $State
        $repositoryPath = [string]$repositorySelection.RepositoryPath
    }
    catch {
        $State.CurrentPageId = 'capture'
        $State.CurrentViewModel = [pscustomobject]@{
            PageId='capture'; Title=$page.Title; Status='Failed'; Lines=@($_.Exception.Message)
        }
        return $State
    }
    $State.CurrentPageId = 'capture'
    if ([string]::IsNullOrWhiteSpace($repositoryPath)) {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'capture'; Title = $page.Title; Status = 'Cancelled'
            Lines = @('Capture planning was cancelled. No plan was created or executed.')
        }
        return $State
    }

    try {
        $catalogResult = Prime.Commands\Invoke-PrimeCommand `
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
        $State.CurrentViewModel = Get-PrimeTuiViewModel `
            -Page $page -CommandResult $catalogResult
        return $State
    }
    if ($repositorySelection.RepositoryId -and
        [string]$repositorySelection.RepositoryId -ine [string]$catalogResult.Data.RepositoryId) {
        $State.CurrentViewModel = [pscustomobject]@{
            PageId='capture'; Title=$page.Title; Status='Failed'
            Lines=@('The repository identity changed after selection. Search again before continuing.')
        }
        return $State
    }
    $State.LastImageRepositoryPath = $repositoryPath

    foreach ($field in @(
            [pscustomobject]@{ Name='DestinationDiskStableId'; Prompt='Repository disk stable identity (not a disk number)' }
            [pscustomobject]@{ Name='DestinationPartitionStableId'; Prompt='Repository partition stable identity (not a drive letter)' }
            [pscustomobject]@{ Name='FriendlyName'; Prompt='Image Set friendly name' }
        )) {
        if ($field.Name -eq 'DestinationDiskStableId' -and
            -not [string]::IsNullOrWhiteSpace([string]$repositorySelection.DiskStableId)) {
            $values[$field.Name] = [string]$repositorySelection.DiskStableId
            continue
        }
        if ($field.Name -eq 'DestinationPartitionStableId' -and
            -not [string]::IsNullOrWhiteSpace([string]$repositorySelection.PartitionStableId)) {
            $values[$field.Name] = [string]$repositorySelection.PartitionStableId
            continue
        }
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

    try { $compression = Select-PrimeTuiCaptureCompression }
    catch {
        $State.CurrentViewModel = [pscustomobject]@{
            PageId='capture';Title=$page.Title;Status='Failed';Lines=@($_.Exception.Message)
        }
        return $State
    }
    if ($null -eq $compression) {
        $State.CurrentViewModel = [pscustomobject]@{
            PageId='capture';Title=$page.Title;Status='Cancelled';Lines=@('Capture was cancelled before planning.')
        }
        return $State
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
        Compression = $compression
    }
    try {
        $result = Prime.Commands\Invoke-PrimeCommand `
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
    $State.CurrentViewModel = Get-PrimeTuiViewModel `
        -Page $page `
        -CommandResult $result
    if ([string]$result.Status -eq 'Succeeded') {
        return Invoke-PrimeTuiConfirmedCapture -State $State -Plan $result.Data
    }
    return $State
}

function Invoke-PrimeTuiConfirmedCapture {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [Parameter(Mandatory)][object]$Plan
    )

    $lines = New-Object System.Collections.Generic.List[string]
    $status = 'Failed'
    try {
        $prepared = Prime.Commands\Invoke-PrimeCommand `
            -Name 'operation.confirmation' -Context $State.PlatformContext `
            -Parameters @{ Plan = $Plan }
        if ([string]$prepared.Status -ne 'Succeeded') {
            throw 'Capture plan could not be prepared for confirmation.'
        }
        $challenge = $prepared.Data
        if ([string]$challenge.OperationId -cne [string]$Plan.OperationId -or
            [string]::IsNullOrWhiteSpace([string]$challenge.RequiredPhrase)) {
            throw 'The confirmation challenge does not identify this capture plan.'
        }
        Write-Host 'Capture review' -ForegroundColor Yellow
        Write-Host "Plan: $($Plan.OperationId)  Provider: $($Plan.ProviderId)"
        Write-Host "Source: $($Plan.Parameters.Source.RootPath)"
        Write-Host "Source disk: $($Plan.Parameters.Source.DiskStableId)"
        Write-Host "Source partition: $($Plan.Parameters.Source.PartitionStableId)"
        Write-Host "Repository: $($Plan.Parameters.Repository.RepositoryPath)"
        Write-Host "Capture priority: $(Get-PrimeTuiPropertyValue $Plan.Parameters 'Compression' 'Balanced')"
        foreach ($mutation in @($Plan.PlannedMutations)) {
            Write-Host ('{0}. {1}: {2} -> {3}' -f $mutation.Sequence,
                $mutation.Action, $mutation.Source, $mutation.Target)
        }
        foreach ($warning in @($challenge.Warnings)) { Write-Host "WARNING: $warning" }
        Write-Host "Create scratch space, DISM diagnostics, image and metadata in: $($Plan.Parameters.Output.StagingPath)"
        Write-Host 'Then verify the image and write checksums and verification evidence.'
        Write-Host "If verification passes, publish by renaming staging to: $([IO.Path]::Combine([string]$Plan.Parameters.Repository.RepositoryPath, [string]$Plan.Parameters.ImageSetId))"
        Write-Host 'If a step fails, preserve staging and stop.'
        $answer = [string](Read-Host 'Capture, verify and publish this image? [y/N]')
        if ($answer.Trim() -notin @('y', 'yes')) {
            $status = 'Cancelled'
            $lines.Add('Capture was cancelled. No capture was executed.')
        }
        else {
            $capture = Prime.Commands\Invoke-PrimeCommand `
                -Name 'capture.execute' -Context $State.PlatformContext `
                -Parameters @{
                    Plan = $Plan; Challenge = $challenge
                    ConfirmedPlanId = $Plan.OperationId; ConfirmationText = [string]$challenge.RequiredPhrase
                }
            $status = [string]$capture.Status
            $staging = Get-PrimeTuiPropertyValue $capture.Data 'StagingPath' ''
            if (-not [string]::IsNullOrWhiteSpace([string]$staging)) {
                $lines.Add("Staged capture: $staging")
            }
            if ($status -in @('Succeeded', 'SucceededWithWarnings')) {
                $verificationPlan = Get-PrimeTuiPropertyValue $capture.Data 'VerificationPlan'
                if ($null -eq $verificationPlan) { throw 'Capture returned no verification plan.' }
                Assert-PrimeTuiCaptureContinuation -ApprovedCapturePlan $Plan -Plan $verificationPlan -Kind Verification
                Write-Host 'Verifying captured image...'
                $verified = Prime.Commands\Invoke-PrimeCommand `
                    -Name 'capture.verify' -Context $State.PlatformContext `
                    -Parameters @{ VerificationPlan = $verificationPlan }
                if ([string]$verified.Status -in @('Succeeded', 'SucceededWithWarnings') -and
                    (Get-PrimeTuiPropertyValue $verified.Data 'Passed' $false) -eq $true) {
                    $status = 'SucceededWithWarnings'
                    $lines.Add('Read-only verification passed.')
                    $completion = Invoke-PrimeTuiCapturePublication -State $State `
                        -VerificationPlan $verificationPlan -VerificationResult $verified -ApprovedCapturePlan $Plan
                    foreach ($line in @($completion.Lines)) { $lines.Add([string]$line) }
                    $status = $completion.Status
                }
                else {
                    $status = 'Failed'
                    $lines.Add('Read-only verification failed. Staging is preserved for inspection.')
                }
                foreach ($errorRecord in @($verified.Errors)) {
                    $lines.Add([string]$errorRecord.Message)
                    $detail = Get-PrimeTuiPropertyValue $errorRecord 'TechnicalDetails' ''
                    if ($detail) { $lines.Add([string]$detail) }
                }
            }
            else { $lines.Add('Capture did not complete. Inspect preserved staging before retrying.') }
            foreach ($errorRecord in @($capture.Errors)) {
                    $lines.Add([string]$errorRecord.Message)
                    $detail = Get-PrimeTuiPropertyValue $errorRecord 'TechnicalDetails' ''
                    if ($detail) { $lines.Add([string]$detail) }
                }
        }
    }
    catch { $lines.Add($_.Exception.Message); $status = 'Failed' }
    $State.CurrentViewModel = [pscustomobject][ordered]@{
        PageId = 'capture'; Title = 'Capture'; Status = $status; Lines = $lines.ToArray()
    }
    $State.LastOperationResult = [pscustomobject]@{
        Name = 'Capture'; Status = $status; Detail = $lines -join ' '
    }
    return $State
}

function Assert-PrimeTuiCaptureContinuation {
    param([object]$ApprovedCapturePlan, [object]$Plan,
        [ValidateSet('Verification','Evidence','Publication')][string]$Kind)
    $approved = $ApprovedCapturePlan.Parameters
    $next = $Plan.Parameters
    $expectedType = @{ Verification='VerifyCapturedImageSet'; Evidence='RecordCaptureVerification'; Publication='PublishImageSet' }[$Kind]
    if ([string]$Plan.OperationType -cne $expectedType -or
        [string]::IsNullOrWhiteSpace([string]$approved.ImageSetId) -or
        [string]$next.ImageSetId -ine [string]$approved.ImageSetId -or
        [string]$next.RepositoryId -ine [string]$approved.Repository.RepositoryId -or
        [string]$next.RepositoryPath -ine [string]$approved.Repository.RepositoryPath) {
        throw 'Capture continuation does not match the approved image and repository.'
    }
    if ($Kind -eq 'Publication') {
        if ([string]$next.StagingOperationId -ine [string]$ApprovedCapturePlan.OperationId -or
            [string]$next.SourcePath -ine [string]$approved.Output.StagingPath -or
            [string]$next.DestinationPath -ine ([IO.Path]::Combine([string]$approved.Repository.RepositoryPath, [string]$approved.ImageSetId))) {
            throw 'Publication paths do not match the approved capture.'
        }
    }
    elseif ([string]$next.CaptureOperationId -ine [string]$ApprovedCapturePlan.OperationId -or
        [string]$next.StagingPath -ine [string]$approved.Output.StagingPath -or
        [string]$next.ImagePath -ine [string]$approved.Output.ImagePath) {
        throw 'Verification paths do not match the approved capture.'
    }
}

function Invoke-PrimeTuiApprovedCaptureMutation {
    param([object]$State, [object]$ApprovedCapturePlan, [object]$Plan,
        [ValidateSet('Evidence','Publication')][string]$Kind)
    Assert-PrimeTuiCaptureContinuation -ApprovedCapturePlan $ApprovedCapturePlan -Plan $Plan -Kind $Kind
    $prepared = Prime.Commands\Invoke-PrimeCommand -Name 'operation.confirmation' `
        -Context $State.PlatformContext -Parameters @{Plan=$Plan}
    if ([string]$prepared.Status -ne 'Succeeded' -or
        [string]$prepared.Data.OperationId -cne [string]$Plan.OperationId -or
        [string]::IsNullOrWhiteSpace([string]$prepared.Data.RequiredPhrase)) {
        throw 'Capture continuation confirmation does not match its plan.'
    }
    $command = if ($Kind -eq 'Evidence') { 'capture.evidence.execute' } else { 'capture.publish.execute' }
    return Prime.Commands\Invoke-PrimeCommand -Name $command -Context $State.PlatformContext -Parameters @{
        Plan=$Plan; Challenge=$prepared.Data; ConfirmedPlanId=$Plan.OperationId
        ConfirmationText=[string]$prepared.Data.RequiredPhrase
    }
}

function Invoke-PrimeTuiCapturePublication {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [Parameter(Mandatory)][object]$VerificationPlan,
        [Parameter(Mandatory)][object]$VerificationResult,
        [Parameter(Mandatory)][object]$ApprovedCapturePlan
    )
    $lines = New-Object System.Collections.Generic.List[string]
    $status = 'Failed'
    try {
        Assert-PrimeTuiCaptureContinuation -ApprovedCapturePlan $ApprovedCapturePlan -Plan $VerificationPlan -Kind Verification
        if ([string]$VerificationResult.Status -notin @('Succeeded','SucceededWithWarnings') -or
            (Get-PrimeTuiPropertyValue $VerificationResult.Data 'Passed' $false) -ne $true) {
            throw 'Verification must pass before evidence recording and publication.'
        }
        Write-Host 'Recording verification evidence...'
        $planned = Prime.Commands\Invoke-PrimeCommand -Name 'capture.evidence.simulate' `
            -Context $State.PlatformContext -Parameters @{VerificationPlan=$VerificationPlan; VerificationResult=$VerificationResult}
        if ([string]$planned.Status -ne 'Succeeded') { throw 'Evidence persistence planning failed.' }
        $recorded = Invoke-PrimeTuiApprovedCaptureMutation -State $State -ApprovedCapturePlan $ApprovedCapturePlan -Plan $planned.Data -Kind Evidence
        if ([string]$recorded.Status -notin @('Succeeded','SucceededWithWarnings')) {
            foreach ($errorRecord in @($recorded.Errors)) { $lines.Add([string]$errorRecord.Message); $lines.Add([string]$errorRecord.TechnicalDetails) }
            throw 'Evidence recording failed.'
        }
        $publicationPlan = Get-PrimeTuiPropertyValue $recorded.Data 'PublicationPlan'
        if ($null -eq $publicationPlan) { throw 'Evidence recording returned no publication plan.' }
        Write-Host 'Publishing verified image...'
        $published = Invoke-PrimeTuiApprovedCaptureMutation -State $State -ApprovedCapturePlan $ApprovedCapturePlan -Plan $publicationPlan -Kind Publication
        if ([string]$published.Status -notin @('Succeeded','SucceededWithWarnings')) {
            foreach ($errorRecord in @($published.Errors)) { $lines.Add([string]$errorRecord.Message); $lines.Add([string]$errorRecord.TechnicalDetails) }
            throw 'Publication failed.'
        }
        $status = [string]$published.Status
        $lines.Add("Published Image Set: $($published.Data.PublishedPath)")
    }
    catch {
        $lines.Add($_.Exception.Message)
        $lines.Add('Inspect preserved repository content before retrying. No automatic retry was performed.')
    }
    return [pscustomobject]@{ Status=$status; Lines=$lines.ToArray() }
}

function Invoke-PrimeTuiConfirmedMutation {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [Parameter(Mandatory)][object]$Plan,
        [Parameter(Mandatory)][string]$CommandName,
        [Parameter(Mandatory)][string]$Label,
        [string[]]$ReviewLines = @()
    )

    $prepared = Prime.Commands\Invoke-PrimeCommand `
        -Name 'operation.confirmation' -Context $State.PlatformContext -Parameters @{ Plan = $Plan }
    if ([string]$prepared.Status -ne 'Succeeded') { throw "Could not prepare confirmation to $Label." }
    $challenge = $prepared.Data
    if ([string]$challenge.OperationId -cne [string]$Plan.OperationId -or
        [string]::IsNullOrWhiteSpace([string]$challenge.RequiredPhrase)) {
        throw 'The confirmation challenge does not identify this plan.'
    }
    Write-Host "Review: $Label" -ForegroundColor Yellow
    Write-Host "Plan: $($Plan.OperationId)  Provider: $($Plan.ProviderId)"
    foreach ($line in $ReviewLines) { Write-Host $line }
    foreach ($mutation in @($Plan.PlannedMutations)) {
        Write-Host ('{0}. {1}: {2} -> {3}' -f $mutation.Sequence,
            $mutation.Action, $mutation.Source, $mutation.Target)
    }
    foreach ($warning in @($challenge.Warnings)) { Write-Host "WARNING: $warning" }
    Write-Host "Required confirmation: $($challenge.RequiredPhrase)"
    $phrase = [string](Read-Host "Type the exact phrase to $Label; anything else cancels")
    if ($phrase -cne [string]$challenge.RequiredPhrase) {
        return [pscustomobject]@{ Status = 'Cancelled'; Data = $null }
    }
    return Prime.Commands\Invoke-PrimeCommand `
        -Name $CommandName -Context $State.PlatformContext -Parameters @{
            Plan = $Plan; Challenge = $challenge
            ConfirmedPlanId = $Plan.OperationId; ConfirmationText = $phrase
        }
}

function Invoke-PrimeTuiDeploymentPlan {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $page = @($State.Pages | Where-Object Id -eq 'deploy')[0]
    $State.CurrentPageId = 'deploy'
    try {
        $repositorySelection = Select-PrimeTuiRepository -State $State -Deployment
        $repositoryPath = [string]$repositorySelection.RepositoryPath
    }
    catch {
        $State.CurrentPageId = 'deploy'
        $State.CurrentViewModel = [pscustomobject]@{
            PageId='deploy'; Title=$page.Title; Status='Failed'; Lines=@($_.Exception.Message)
        }
        return $State
    }
    $State.CurrentPageId = 'deploy'
    if ([string]::IsNullOrWhiteSpace($repositoryPath)) {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'deploy'; Title = $page.Title; Status = 'Cancelled'
            Lines = @('Deployment planning was cancelled. No plan was created or executed.')
        }
        return $State
    }

    try {
        $catalogResult = Prime.Commands\Invoke-PrimeCommand `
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
        $State.CurrentViewModel = Get-PrimeTuiViewModel `
            -Page $page -CommandResult $catalogResult
        return $State
    }
    if ($repositorySelection.RepositoryId -and
        [string]$repositorySelection.RepositoryId -ine [string]$catalogResult.Data.RepositoryId) {
        $State.CurrentViewModel = [pscustomobject]@{
            PageId='deploy'; Title=$page.Title; Status='Failed'
            Lines=@('The repository identity changed after selection. Search again before continuing.')
        }
        return $State
    }
    $State.LastImageRepositoryPath = $repositoryPath

    $values = [ordered]@{}
    try {
        $selectedImage = Select-PrimeTuiCatalogImage -Catalog $catalogResult.Data -CaptureType GeneralizedDeployment
        $values.ImageSetId = [string]$selectedImage.ImageSetId
    }
    catch {
        $status = if ($_.Exception -is [OperationCanceledException]) { 'Cancelled' } else { 'Failed' }
        $State.CurrentViewModel = [pscustomobject]@{
            PageId='deploy'; Title=$page.Title; Status=$status; Lines=@($_.Exception.Message)
        }
        return $State
    }
    foreach ($field in @(
            [pscustomobject]@{ Name='ImageIndex'; Prompt='Image index (positive whole number)' }
            [pscustomobject]@{ Name='RepositoryDiskStableId'; Prompt='Repository disk stable identity' }
            [pscustomobject]@{ Name='RepositoryPartitionStableId'; Prompt='Repository partition stable identity' }
            [pscustomobject]@{ Name='TargetDiskStableId'; Prompt='Target GPT disk stable identity' }
            [pscustomobject]@{ Name='TargetWindowsPartitionStableId'; Prompt='Target Windows partition stable identity' }
            [pscustomobject]@{ Name='TargetWindowsRoot'; Prompt='Target Windows partition root path' }
            [pscustomobject]@{ Name='TargetSystemPartitionStableId'; Prompt='Target EFI system partition stable identity' }
            [pscustomobject]@{ Name='TargetSystemRoot'; Prompt='Target EFI system partition root path' }
        )) {
        if ($field.Name -eq 'RepositoryDiskStableId' -and
            -not [string]::IsNullOrWhiteSpace([string]$repositorySelection.DiskStableId)) {
            $values[$field.Name] = [string]$repositorySelection.DiskStableId
            continue
        }
        if ($field.Name -eq 'RepositoryPartitionStableId' -and
            -not [string]::IsNullOrWhiteSpace([string]$repositorySelection.PartitionStableId)) {
            $values[$field.Name] = [string]$repositorySelection.PartitionStableId
            continue
        }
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
        $inventoryResult = Prime.Commands\Invoke-PrimeCommand `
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
        $State.CurrentViewModel = Get-PrimeTuiViewModel `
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
        (Get-PrimeTuiPropertyValue $targetDisks[0] `
            'AddressableForMutation' $false) -eq $true -and
        (Get-PrimeTuiPropertyValue $targetDisks[0] `
            'IsBoot' $true) -ne $true -and
        (Get-PrimeTuiPropertyValue $targetDisks[0] `
            'IsSystem' $true) -ne $true -and
        (Get-PrimeTuiPropertyValue $targetDisks[0] `
            'IsOffline' $true) -ne $true -and
        (Get-PrimeTuiPropertyValue $targetDisks[0] `
            'IsReadOnly' $true) -ne $true -and
        (Get-PrimeTuiPropertyValue $windowsPartitions[0] `
            'AddressableForMutation' $false) -eq $true -and
        (Get-PrimeTuiPropertyValue $windowsPartitions[0] `
            'IsBoot' $true) -ne $true -and
        (Get-PrimeTuiPropertyValue $windowsPartitions[0] `
            'IsSystem' $true) -ne $true -and
        (Get-PrimeTuiPropertyValue $systemPartitions[0] `
            'AddressableForMutation' $false) -eq $true -and
        (Get-PrimeTuiPropertyValue $systemPartitions[0] `
            'IsBoot' $true) -ne $true -and
        (Get-PrimeTuiPropertyValue $systemPartitions[0] `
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
        $planResult = Prime.Commands\Invoke-PrimeCommand `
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
    $State.CurrentViewModel = Get-PrimeTuiViewModel `
        -Page $page -CommandResult $planResult
    if ([string]$planResult.Status -eq 'Succeeded') {
        foreach ($line in @($State.CurrentViewModel.Lines)) { Write-Host $line }
        $action = [string](Read-Host 'Enter E to review deployment to a prepared empty target; blank keeps this plan only')
        if ($action -ceq 'E') {
            return Invoke-PrimeTuiConfirmedDeployment -State $State -Plan $planResult.Data
        }
    }
    return $State
}

function Invoke-PrimeTuiConfirmedDeployment {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [Parameter(Mandatory)][object]$Plan
    )

    $lines = New-Object System.Collections.Generic.List[string]
    $status = 'Failed'
    try {
        $source = $Plan.Parameters.Source
        $target = $Plan.Parameters.Target
        $review = @(
            "Image Set: $($source.ImageSetId)  Index: $($source.ImageIndex)"
            "Source image: $($source.ImagePath)"
            "Repository: $($source.RepositoryPath)"
            "Repository disk: $($source.RepositoryDiskStableId)  Partition: $($source.RepositoryPartitionStableId)"
            "Target disk: $($target.DiskStableId)"
            "Windows partition: $($target.WindowsPartitionStableId)  Root: $($target.WindowsRoot)"
            "EFI partition: $($target.SystemPartitionStableId)  Root: $($target.SystemRoot)"
            'The Windows target must be empty. This operation does not clear or format it.'
        )
        $executed = Invoke-PrimeTuiConfirmedMutation -State $State -Plan $Plan `
            -CommandName 'deployment.execute' -Label 'deploy Windows' -ReviewLines $review
        $status = [string]$executed.Status
        if ($status -eq 'Cancelled') {
            if ($null -eq $executed.Data) {
                $lines.Add('Deployment was cancelled before execution. No deployment was executed.')
            }
            else {
                $lines.Add('Deployment execution was cancelled. Inspect the target; partial changes may remain.')
            }
        }
        else {
            $evidencePath = Get-PrimeTuiPropertyValue $executed.Data 'EvidencePath' ''
            if (-not [string]::IsNullOrWhiteSpace([string]$evidencePath)) {
                $lines.Add("Deployment evidence: $evidencePath")
            }
            if ($status -in @('Succeeded', 'SucceededWithWarnings')) {
                $verificationPlan = Get-PrimeTuiPropertyValue $executed.Data 'VerificationPlan'
                if ($null -eq $verificationPlan) { throw 'Deployment returned no verification plan.' }
                $verified = Prime.Commands\Invoke-PrimeCommand `
                    -Name 'deployment.verify' -Context $State.PlatformContext `
                    -Parameters @{ VerificationPlan = $verificationPlan }
                if ([string]$verified.Status -in @('Succeeded', 'SucceededWithWarnings') -and
                    (Get-PrimeTuiPropertyValue $verified.Data 'Passed' $false) -eq $true) {
                    $status = 'SucceededWithWarnings'
                    $lines.Add('Offline structural deployment verification passed. Windows boot has not been tested.')
                }
                else {
                    $status = 'Failed'
                    $lines.Add('Offline deployment verification failed. Inspect the target before retrying.')
                }
                foreach ($errorRecord in @($verified.Errors)) { $lines.Add([string]$errorRecord.Message) }
            }
            else { $lines.Add('Deployment did not complete. Inspect the target before retrying; partial changes may remain.') }
            foreach ($errorRecord in @($executed.Errors)) { $lines.Add([string]$errorRecord.Message) }
        }
    }
    catch { $lines.Add($_.Exception.Message); $status = 'Failed' }
    $State.CurrentViewModel = [pscustomobject][ordered]@{
        PageId = 'deploy'; Title = 'Deploy Generalized Image'; Status = $status; Lines = $lines.ToArray()
    }
    $State.LastOperationResult = [pscustomobject]@{
        Name = 'Deployment'; Status = $status; Detail = $lines -join ' '
    }
    return $State
}

function Invoke-PrimeTuiBootRepairPlan {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $page = @($State.Pages | Where-Object Id -eq 'boot-repair')[0]
    $State.CurrentPageId = 'boot-repair'
    try {
        $selection = Select-PrimeTuiWindowsInstallation -State $State
        if ($null -eq $selection) {
            $State.CurrentViewModel = [pscustomobject]@{
                PageId='boot-repair'; Title=$page.Title; Status='Cancelled'
                Lines=@('Boot-repair diagnosis was cancelled. No plan was created or executed.')
            }
            return $State
        }
        $source = $selection.Installation
        $efiChoices = @(foreach ($partition in @($selection.Inventory.Partitions)) {
            if ($partition.DiskNumber -ne $source.DiskNumber -or
                [string]$partition.PartitionRole -ne 'EfiSystem' -or
                [string]::IsNullOrWhiteSpace([string]$partition.StableId)) { continue }
            $paths = @($partition.AccessPaths | Where-Object {
                -not [string]::IsNullOrWhiteSpace([string]$_)
            })
            if ($paths.Count -eq 0) { continue }
            $drivePaths = @($paths | Where-Object { $_ -match '^[A-Za-z]:\\$' })
            $path = if ($drivePaths.Count) { $drivePaths[0] } else { $paths[0] }
            [pscustomobject]@{ RootPath=$path; Partition=$partition }
        })
        if ($efiChoices.Count -eq 0) { throw 'No accessible EFI partition was found on the selected disk. Review Storage Inventory.' }
        for ($i=0; $i -lt $efiChoices.Count; $i++) {
            Write-Host ('{0}. EFI {1} - Disk {2}, Partition {3}' -f ($i+1),
                $efiChoices[$i].RootPath, $source.DiskNumber, $efiChoices[$i].Partition.PartitionNumber)
        }
        $answer = [string](Read-Host 'EFI partition number (blank to cancel)')
        if ([string]::IsNullOrWhiteSpace($answer)) {
            $State.CurrentViewModel = [pscustomobject]@{
                PageId='boot-repair'; Title=$page.Title; Status='Cancelled'
                Lines=@('Boot-repair diagnosis was cancelled. No plan was created or executed.')
            }
            return $State
        }
        [int]$number=0
        if (-not [int]::TryParse($answer,[ref]$number) -or $number -lt 1 -or $number -gt $efiChoices.Count) {
            throw 'Select a displayed EFI partition number.'
        }
        $efi = $efiChoices[$number-1]
        $values = [ordered]@{
            DiskStableId=$source.DiskStableId; WindowsPartitionStableId=$source.PartitionStableId
            WindowsRoot=$source.RootPath; SystemPartitionStableId=$efi.Partition.StableId
            SystemRoot=$efi.RootPath
        }
        $inventoryResult = [pscustomobject]@{ Data=$selection.Inventory }
    }
    catch {
        $State.CurrentViewModel = [pscustomobject]@{
            PageId='boot-repair'; Title=$page.Title; Status='Failed'; Lines=@($_.Exception.Message)
        }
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
        $diagnosisResult = Prime.Commands\Invoke-PrimeCommand `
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
        $State.CurrentViewModel = Get-PrimeTuiViewModel `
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
        $planResult = Prime.Commands\Invoke-PrimeCommand `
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
    $State.CurrentViewModel = Get-PrimeTuiViewModel `
        -Page $page -CommandResult $planResult
    return $State
}

function Invoke-PrimeTuiLayoutPlan {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $page = @($State.Pages | Where-Object Id -eq 'layout')[0]
    $State.CurrentPageId = 'layout'
    try {
        $repositorySelection = Select-PrimeTuiRepository -State $State
        $repositoryPath = [string]$repositorySelection.RepositoryPath
    }
    catch {
        $State.CurrentPageId = 'layout'
        $State.CurrentViewModel = [pscustomobject]@{
            PageId='layout'; Title=$page.Title; Status='Failed'; Lines=@($_.Exception.Message)
        }
        return $State
    }
    $State.CurrentPageId = 'layout'
    if ([string]::IsNullOrWhiteSpace($repositoryPath)) {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'layout'; Title = $page.Title; Status = 'Cancelled'
            Lines = @('Layout planning was cancelled. No plan was created or executed.')
        }
        return $State
    }

    try {
        $catalogResult = Prime.Commands\Invoke-PrimeCommand `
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
        $State.CurrentViewModel = Get-PrimeTuiViewModel `
            -Page $page -CommandResult $catalogResult
        return $State
    }
    if ($repositorySelection.RepositoryId -and
        [string]$repositorySelection.RepositoryId -ine [string]$catalogResult.Data.RepositoryId) {
        $State.CurrentViewModel = [pscustomobject]@{
            PageId='layout'; Title=$page.Title; Status='Failed'
            Lines=@('The repository identity changed after selection. Search again before continuing.')
        }
        return $State
    }
    $State.LastImageRepositoryPath = $repositoryPath

    try {
        $selectedImage = Select-PrimeTuiCatalogImage -Catalog $catalogResult.Data
        $enteredImageSetId = [string]$selectedImage.ImageSetId
    }
    catch {
        $status = if ($_.Exception -is [OperationCanceledException]) { 'Cancelled' } else { 'Failed' }
        $State.CurrentViewModel = [pscustomobject]@{
            PageId='layout'; Title=$page.Title; Status=$status; Lines=@($_.Exception.Message)
        }
        return $State
    }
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
        $layoutResult = Prime.Commands\Invoke-PrimeCommand `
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
        $State.CurrentViewModel = Get-PrimeTuiViewModel `
            -Page $page -CommandResult $layoutResult
        return $State
    }

    try {
        $inventoryResult = Prime.Commands\Invoke-PrimeCommand `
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
        $State.CurrentViewModel = Get-PrimeTuiViewModel `
            -Page $page -CommandResult $inventoryResult
        return $State
    }
    $targetDisks = @($inventoryResult.Data.Disks | Where-Object {
            [string]$_.StableId -ieq $targetDiskStableId.Trim()
        })
    $targetIsSafe = $targetDisks.Count -eq 1 -and
        (Get-PrimeTuiPropertyValue $targetDisks[0] `
            'AddressableForMutation' $false) -eq $true -and
        (Get-PrimeTuiPropertyValue $targetDisks[0] `
            'IsBoot' $null) -is [bool] -and
        (Get-PrimeTuiPropertyValue $targetDisks[0] `
            'IsBoot' $true) -ne $true -and
        (Get-PrimeTuiPropertyValue $targetDisks[0] `
            'IsSystem' $null) -is [bool] -and
        (Get-PrimeTuiPropertyValue $targetDisks[0] `
            'IsSystem' $true) -ne $true -and
        (Get-PrimeTuiPropertyValue $targetDisks[0] `
            'IsReadOnly' $null) -is [bool] -and
        (Get-PrimeTuiPropertyValue $targetDisks[0] `
            'IsReadOnly' $true) -ne $true -and
        (Get-PrimeTuiPropertyValue $targetDisks[0] `
            'IsOffline' $null) -is [bool] -and
        (Get-PrimeTuiPropertyValue $targetDisks[0] `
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
        $planResult = Prime.Commands\Invoke-PrimeCommand `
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
    $State.CurrentViewModel = Get-PrimeTuiViewModel `
        -Page $page -CommandResult $planResult
    return $State
}

function Update-PrimeTuiViewModel {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [switch]$Force
    )

    $page = @($State.Pages | Where-Object Id -eq $State.CurrentPageId)
    if ($page.Count -ne 1) {
        throw "Unknown TUI page: $($State.CurrentPageId)"
    }
    # The immediate "Loading..." acknowledgement is only valid until this runs.
    if ([string](Get-PrimeTuiPropertyValue $State 'LastMessage' '') -like 'Loading *') {
        $State.LastMessage = $null
    }
    if (-not $Force) {
        $cached = Get-PrimeTuiCachedViewModel -State $State -Page $page[0]
        if ($null -ne $cached) {
            $State.CurrentViewModel = $cached.ViewModel
            Set-PrimeTuiStateValue $State 'LastLoad' ([pscustomobject]@{
                    PageId = [string]$page[0].Id
                    Seconds = $cached.LoadSeconds
                    FromCache = $true
                    LoadedAtUtc = $cached.LoadedAtUtc
                })
            return $State
        }
    }
    $stopwatch = [Diagnostics.Stopwatch]::StartNew()
    try {
        $result = Invoke-PrimeTuiPageCommand `
            -Page $page[0] `
            -PlatformContext $State.PlatformContext
        $State.CurrentViewModel = Get-PrimeTuiViewModel `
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
    $stopwatch.Stop()
    $loadedAt = [DateTime]::UtcNow
    # Only read-only display pages report a load time. Pages that launch a
    # console (Diagnostic PowerShell, Command Prompt) would otherwise report how
    # long the technician kept that console open.
    if ([int](Get-PrimeTuiPropertyValue $page[0] 'CacheSeconds' 0) -gt 0) {
        Set-PrimeTuiStateValue $State 'LastLoad' ([pscustomobject]@{
                PageId = [string]$page[0].Id
                Seconds = $stopwatch.Elapsed.TotalSeconds
                FromCache = $false
                LoadedAtUtc = $loadedAt
            })
    }
    else { Set-PrimeTuiStateValue $State 'LastLoad' $null }
    # Only successful read-only views are reusable; failures are always retried.
    $cache = Get-PrimeTuiPropertyValue $State 'PageCache'
    if ([int](Get-PrimeTuiPropertyValue $page[0] 'CacheSeconds' 0) -gt 0 -and
            $null -ne $cache -and
            [string]$State.CurrentViewModel.Status -ne 'Failed') {
        $cache[[string]$page[0].Id] = [pscustomobject]@{
            ViewModel = $State.CurrentViewModel
            LoadedAtUtc = $loadedAt
            LoadSeconds = $stopwatch.Elapsed.TotalSeconds
        }
    }
    return $State
}

function Format-PrimeTuiBytes {
    param([object]$Bytes)
    if ($null -eq $Bytes) { return 'free space unknown' }
    return ('{0:N1} GB free' -f ([double]$Bytes / 1GB))
}

function Select-PrimeTuiBrowserProfile {
    <#
    .SYNOPSIS
    Lists saved browser profiles found on connected drives and returns the
    explicitly selected profile root, or '' when cancelled. Offers creating a
    new profile on an explicitly selected drive after a Y/N confirmation.
    Never selects or creates a profile on its own.
    #>
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)
    Write-Host 'Finding saved browser profiles on connected drives...'
    $result = Prime.Commands\Invoke-PrimeCommand -Name 'tools.browser.profiles' -Context $State.PlatformContext
    if ($result.Status -ne 'Succeeded') { throw 'Saved browser profiles could not be listed.' }
    foreach ($warning in @(Get-PrimeTuiPropertyValue $result.Data 'SearchWarnings' @())) { Write-Host $warning }
    $profiles = @($result.Data.Profiles | Where-Object CanSelect -eq $true)
    foreach ($entry in @($result.Data.Profiles | Where-Object CanSelect -ne $true)) {
        Write-Host ('Unavailable: {0} - {1} {2}' -f $entry.ProfileRoot, $entry.State, $entry.Reason)
    }
    for ($i = 0; $i -lt $profiles.Count; $i++) {
        $entry = $profiles[$i]
        Write-Host ('{0}. {1} - {2} (Disk {3}, Partition {4})' -f ($i + 1), $entry.FriendlyName,
            $entry.ProfileRoot, $entry.DiskNumber, $entry.PartitionNumber)
    }
    if ($profiles.Count -eq 0) {
        # Nothing to select: go straight to creating one. Drive choice, name and
        # the Y/N confirmation are still explicit.
        Write-Host 'No saved browser profiles were found. Creating a new one.'
        return (New-PrimeTuiBrowserProfile -State $State -Listing $result.Data)
    }
    $answer = ([string](Read-Host 'Profile number, N to create a new profile, or blank to cancel')).Trim()
    if ([string]::IsNullOrWhiteSpace($answer)) { return '' }
    if ($answer -ieq 'N') { return (New-PrimeTuiBrowserProfile -State $State -Listing $result.Data) }
    [int]$number = 0
    if (-not [int]::TryParse($answer, [ref]$number) -or $number -lt 1 -or $number -gt $profiles.Count) {
        throw 'Select a displayed profile number.'
    }
    return [string]$profiles[$number - 1].ProfileRoot
}

function New-PrimeTuiBrowserProfile {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State, [Parameter(Mandatory)][object]$Listing)
    $drives = @($Listing.Drives | Where-Object CanCreate -eq $true)
    foreach ($drive in @($Listing.Drives | Where-Object CanCreate -ne $true)) {
        Write-Host ('Not eligible: {0} {1} - {2}' -f $drive.Root, $drive.Label, $drive.Reason)
    }
    if ($drives.Count -eq 0) { throw 'No connected drive can hold a new browser profile.' }
    for ($i = 0; $i -lt $drives.Count; $i++) {
        $drive = $drives[$i]
        Write-Host ('{0}. {1} {2} [{3}] {4} (Disk {5}, Partition {6})' -f ($i + 1), $drive.Root, $drive.Label,
            $drive.FileSystem, (Format-PrimeTuiBytes $drive.FreeBytes), $drive.DiskNumber, $drive.PartitionNumber)
    }
    $answer = ([string](Read-Host 'Drive number for the new profile (blank to cancel)')).Trim()
    if ([string]::IsNullOrWhiteSpace($answer)) { return '' }
    [int]$number = 0
    if (-not [int]::TryParse($answer, [ref]$number) -or $number -lt 1 -or $number -gt $drives.Count) {
        throw 'Select a displayed drive number.'
    }
    $drive = $drives[$number - 1]
    $name = ([string](Read-Host 'Profile name (letters, numbers, spaces, . _ -; blank to cancel)')).Trim()
    if ([string]::IsNullOrWhiteSpace($name)) { return '' }
    if ($name -notmatch '^[A-Za-z0-9 _.-]{1,64}$') { throw 'Profile names may use letters, numbers, spaces, . _ and - (up to 64 characters).' }
    Write-Host ('This creates {0}EvacBrowser on Disk {1}, Partition {2}. Browsing history, bookmarks and settings saved there are readable by anyone with the drive.' -f
        $drive.Root, $drive.DiskNumber, $drive.PartitionNumber)
    $confirm = ([string](Read-Host 'Create this profile? (Y/N)')).Trim()
    if ($confirm -ine 'Y') { return '' }
    $created = Prime.Commands\Invoke-PrimeCommand -Name 'tools.browser.profile.create' `
        -Context $State.PlatformContext -Parameters @{ Root = [string]$drive.Root; FriendlyName = $name }
    if ($created.Status -ne 'Succeeded') {
        $detail = @($created.Errors | ForEach-Object { Get-PrimeTuiPropertyValue $_ 'TechnicalDetails' '' }) -join ' '
        throw ('The browser profile could not be created. {0}' -f $detail)
    }
    return [string]$created.Data.ProfileRoot
}

function Set-PrimeTuiBrowserCancelled {
    param([object]$State, [object]$Page)
    $State.CurrentViewModel = [pscustomobject][ordered]@{
        PageId = 'browser'; Title = $Page.Title; Status = 'Cancelled'
        Lines = @('Browser launch cancelled. Nothing was opened or created.')
    }
    return $State
}

function Invoke-PrimeTuiBrowseFiles {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $State.CurrentPageId = 'browse-files'
    try {
        $root = [string]$State.PlatformContext.PlatformRoot
        if ([string]::IsNullOrWhiteSpace($root)) { throw 'EVAC runtime folder is not available.' }
        & (Join-Path $root 'launcher/Start-ScoutExplorerPlusPlus.ps1')
        $status = 'Completed'
        $lines = @('Opened Explorer++. Scout remains available in this console.')
    }
    catch {
        $status = 'Failed'
        $lines = @('Explorer++ was not opened.', $_.Exception.Message)
    }
    $State.CurrentViewModel = [pscustomobject][ordered]@{
        PageId = 'browse-files'; Title = 'Browse Files'; Status = $status; Lines = $lines
    }
    return $State
}

function Invoke-PrimeTuiBrowser {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $page = @($State.Pages | Where-Object Id -eq 'browser')[0]
    $State.CurrentPageId = 'browser'
    $parameters = @{}
    try {
        Write-Host '1. Temporary session (nothing is kept after the browser closes)'
        Write-Host '2. Saved profile on a drive (bookmarks, history and settings are kept)'
        $mode = ([string](Read-Host 'Browser session number (blank to cancel)')).Trim()
        switch ($mode) {
            '' { return (Set-PrimeTuiBrowserCancelled -State $State -Page $page) }
            '1' { }
            '2' {
                $profileRoot = Select-PrimeTuiBrowserProfile -State $State
                if ([string]::IsNullOrWhiteSpace($profileRoot)) {
                    return (Set-PrimeTuiBrowserCancelled -State $State -Page $page)
                }
                $parameters.ProfileRoot = $profileRoot
                Write-Host 'Close the browser before shutting down so the profile is saved cleanly.'
            }
            default { throw 'Select 1 or 2.' }
        }
        $result = Prime.Commands\Invoke-PrimeCommand -Name 'tools.browser' `
            -Context $State.PlatformContext -Parameters $parameters
        $State.CurrentViewModel = Get-PrimeTuiViewModel -Page $page -CommandResult $result
    }
    catch {
        $State.CurrentViewModel = [pscustomobject][ordered]@{
            PageId = 'browser'; Title = $page.Title; Status = 'Failed'
            Lines = @('The browser was not opened.', $_.Exception.Message)
        }
    }
    return $State
}
