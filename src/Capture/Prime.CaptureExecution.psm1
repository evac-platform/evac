#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$srcRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $srcRoot 'Core/Time/Prime.Time.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Core/Operations/Prime.Core.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Core/Confirmation/Prime.Confirmation.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Core/Journaling/Prime.Journaling.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Storage/Prime.Storage.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Repositories/Prime.Repositories.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Imaging/Engine/Prime.Imaging.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Capture/Prime.CapturePlanning.psd1') -ErrorAction Stop

function Assert-PrimeCaptureExecutionPlan {
    param ([Parameter(Mandatory)][object]$Plan)
    if ($Plan.SchemaId -notin @('evac.operation-plan','winpe-recovery.operation-plan') -or
            $Plan.SchemaVersion -ne '1.0' -or
            $Plan.OperationType -ne 'CaptureOfflineWindows' -or
            -not $Plan.IsMutating -or
            @($Plan.PlannedMutations).Count -ne 3) {
        throw 'Capture execution requires a supported three-stage capture plan.'
    }
    if ($Plan.Parameters.Output.Format -ne 'WIM' -or
            [IO.Path]::GetExtension([string]$Plan.Parameters.Output.ImagePath) -ine '.wim') {
        throw 'Capture execution currently supports only a planned single-WIM output.'
    }
    if ($Plan.Parameters.CaptureType -ne 'WindowsVolumeCapture') {
        throw 'Initial capture execution supports only WindowsVolumeCapture plans.'
    }
}

function Assert-PrimeCaptureExecutionIdentity {
    param ([Parameter(Mandatory)][object]$RuntimeIdentity)
    if ($RuntimeIdentity.SchemaId -notin @('evac.runtime-build','winpe-recovery.runtime-build') -or
            [string]::IsNullOrWhiteSpace([string]$RuntimeIdentity.PlatformVersion)) {
        throw 'A supported embedded runtime build identity is required.'
    }
}

function Assert-PrimeCaptureExecutionState {
    param ([Parameter(Mandatory)][object]$Plan)

    $sourceRoot = [string]$Plan.Parameters.Source.RootPath
    if (-not (Test-Path -LiteralPath $sourceRoot -PathType Container) -or
            -not (Test-Path -LiteralPath $Plan.Parameters.Source.SystemHivePath -PathType Leaf)) {
        throw 'The explicitly planned offline Windows source is no longer available.'
    }
    $repositories = @(Find-PrimeImageRepository `
            -SearchRoot ([string]$Plan.Parameters.Repository.RepositoryPath))
    if ($repositories.Count -ne 1 -or $repositories[0].State -ne 'Available' -or
            -not ([string]$repositories[0].RepositoryId).Equals(
                [string]$Plan.Parameters.Repository.RepositoryId,
                [StringComparison]::OrdinalIgnoreCase)) {
        throw 'The explicit repository identity or state changed after simulation.'
    }
    if (Test-Path -LiteralPath $Plan.Parameters.Output.StagingPath) {
        throw 'The operation staging path already exists.'
    }

    $inventory = Get-PrimeStorageInventory
    $bindingProperty = $Plan.Parameters.PSObject.Properties['PhysicalBinding']
    if ($null -eq $bindingProperty -or $null -eq $bindingProperty.Value) {
        throw 'Capture execution requires a new plan with explicit physical source and destination identities.'
    }
    $binding = $bindingProperty.Value
    $qualificationProperty = $binding.PSObject.Properties['QualificationFixture']
    $qualificationFixture = $null -ne $qualificationProperty -and
        [bool]$qualificationProperty.Value
    [void](Get-PrimeCaptureStorageBinding `
        -SourceRoot $sourceRoot `
        -SourcePartitionStableId $Plan.Parameters.Source.PartitionStableId `
        -SourceDiskStableId $Plan.Parameters.Source.DiskStableId `
        -SourceSizeBytes $Plan.Parameters.Source.SizeBytes `
        -RepositoryPath $Plan.Parameters.Repository.RepositoryPath `
        -DestinationDiskStableId $binding.DestinationDiskStableId `
        -DestinationPartitionStableId $binding.DestinationPartitionStableId `
        -Inventory $inventory `
        -AllowVirtualFixture:$qualificationFixture)
    $partitions = @($inventory.Partitions | Where-Object {
            -not [string]::IsNullOrWhiteSpace([string]$_.StableId) -and
            ([string]$_.StableId).Equals(
                [string]$Plan.Parameters.Source.PartitionStableId,
                [StringComparison]::OrdinalIgnoreCase)
        })
    if ($partitions.Count -ne 1 -or
            [UInt64]$partitions[0].SizeBytes -ne [UInt64]$Plan.Parameters.Source.SizeBytes) {
        throw 'The source partition stable identity or size changed after simulation.'
    }
}

function Write-PrimeCaptureJson {
    param ([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][object]$Value)
    $json = $Value | ConvertTo-Json -Depth 20
    [IO.File]::WriteAllText($Path, $json + [Environment]::NewLine, [Text.Encoding]::UTF8)
}

function Write-PrimeCaptureMetadata {
    param (
        [Parameter(Mandatory)][object]$Plan,
        [Parameter(Mandatory)][object]$RuntimeIdentity,
        [Parameter(Mandatory)][object]$CaptureData
    )
    $staging = [string]$Plan.Parameters.Output.StagingPath
    $relativeImage = 'images/' + [IO.Path]::GetFileName([string]$CaptureData.ImagePath)
    $imageSetId = [string]$Plan.Parameters.ImageSetId
    $now = (Get-PrimeUtcNow).ToString('o')
    $manifest = [pscustomobject][ordered]@{
        SchemaId = 'evac.image-set-manifest'; SchemaVersion = '1.0'
        ImageSetId = $imageSetId; CreatedAtUtc = $now
        CaptureType = [string]$Plan.Parameters.CaptureType
        VerificationStatus = 'NotRun'; ParentImageSetId = $null
        Images = @([pscustomobject][ordered]@{ Path = $relativeImage; Format = 'WIM'; ImageIndex = 1; SizeBytes = [UInt64]$CaptureData.SizeBytes })
        Provenance = [pscustomobject][ordered]@{ OperationId = [string]$Plan.OperationId; PlatformVersion = [string]$RuntimeIdentity.PlatformVersion; GitCommit = $RuntimeIdentity.GitCommit; ProviderId = [string]$Plan.ProviderId }
        GeneralizationDeclaration = $Plan.Parameters.GeneralizationDeclaration
    }
    $metadata = [pscustomobject][ordered]@{ SchemaId = 'evac.image-set-metadata'; SchemaVersion = '1.0'; ImageSetId = $imageSetId; FriendlyName = [string]$Plan.Parameters.FriendlyName; Version = $null; Description = $null; Tags = @(); UpdatedAtUtc = $now }
    $layout = if ($null -ne $Plan.Parameters.LayoutSnapshot) { $Plan.Parameters.LayoutSnapshot } else { [pscustomobject][ordered]@{ SchemaId = 'evac.image-set-layout'; SchemaVersion = '1.0'; ImageSetId = $imageSetId; LayoutKind = 'WindowsVolume'; BootMode = $null; PartitionStyle = $null; DiskSizeBytes = $null; LogicalSectorSize = $null; PhysicalSectorSize = $null; Partitions = @([pscustomobject][ordered]@{ Order = 1; Role = 'Windows'; Type = $null; OffsetBytes = $null; SizeBytes = [UInt64]$Plan.Parameters.Source.SizeBytes; Filesystem = 'NTFS'; GptAttributes = $null; HistoricalGuid = [string]$Plan.Parameters.Source.PartitionStableId; HistoricalDriveLetter = $null }) } }
    Write-PrimeCaptureJson (Join-Path $staging 'manifest.json') $manifest
    Write-PrimeCaptureJson (Join-Path $staging 'metadata.json') $metadata
    Write-PrimeCaptureJson (Join-Path $staging 'layout.json') $layout
}

function Save-PrimeCaptureJournalState {
    param (
        [Parameter(Mandatory)][object]$Journal,
        [Parameter(Mandatory)][string]$JournalRoot
    )

    return Save-PrimeOperationJournalSnapshot `
        -Journal $Journal `
        -JournalRoot $JournalRoot
}

function New-PrimeCaptureCancellationResult {
    param (
        [Parameter(Mandatory)][object]$Plan,
        [Parameter(Mandatory)][object]$Journal,
        [Parameter(Mandatory)][string]$JournalRoot
    )

    $journal = Add-PrimeOperationCheckpoint `
        $Journal CancellationRequested
    $latestSnapshot = $null
    if (Test-Path -LiteralPath $JournalRoot -PathType Container) {
        $latestSnapshot = Save-PrimeCaptureJournalState `
            -Journal $journal `
            -JournalRoot $JournalRoot
    }
    $journal = Add-PrimeOperationCheckpoint $journal OperationCancelled
    if (Test-Path -LiteralPath $JournalRoot -PathType Container) {
        $latestSnapshot = Save-PrimeCaptureJournalState `
            -Journal $journal `
            -JournalRoot $JournalRoot
    }

    return New-PrimeOperationResult `
        -OperationId $Plan.OperationId `
        -OperationType CaptureOfflineWindows `
        -Status Cancelled `
        -ProviderId $Plan.ProviderId `
        -Data ([pscustomobject]@{
            StagingPath = $Plan.Parameters.Output.StagingPath
            PreservedForInspection = (Test-Path `
                -LiteralPath $Plan.Parameters.Output.StagingPath)
            Journal = $journal
            JournalRoot = $(if ($latestSnapshot) { $JournalRoot } else { $null })
            LatestJournalSnapshot = $latestSnapshot
        }) `
        -Warnings @(
            'Capture cancellation was honored at a bounded stage boundary.'
            'Any operation-owned staging was preserved for inspection.'
        )
}

function Invoke-PrimeOfflineCapture {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param (
        [Parameter(Mandatory)][object]$Plan,
        [Parameter(Mandatory)][object]$Challenge,
        [Parameter(Mandatory)][Guid]$ConfirmedPlanId,
        [Parameter(Mandatory)][AllowEmptyString()][string]$ConfirmationText,
        [Parameter(Mandatory)][object]$RuntimeIdentity,
        [object[]]$Providers = @(Get-PrimeImagingProviders),
        [System.Threading.CancellationToken]$CancellationToken =
            [System.Threading.CancellationToken]::None
    )

    Assert-PrimeCaptureExecutionPlan $Plan
    Assert-PrimeCaptureExecutionIdentity $RuntimeIdentity
    [void](Test-PrimeOperationConfirmation -OperationPlan $Plan -Challenge $Challenge -ConfirmedPlanId $ConfirmedPlanId -ConfirmationText $ConfirmationText)
    Assert-PrimeCaptureExecutionState $Plan
    [void](Select-PrimeImagingProvider -Capability CaptureOfflineWindows -Providers $Providers -PreferredProviderId $Plan.ProviderId -IsMutating $true)
    if (-not $PSCmdlet.ShouldProcess($Plan.Parameters.Output.StagingPath, 'Execute confirmed offline capture plan')) {
        return [pscustomobject]@{ OperationId = $Plan.OperationId; Status = 'WhatIf' }
    }

    $journalRoot = Join-Path `
        ([string]$Plan.Parameters.Output.StagingPath) `
        '.journal'
    $journal = New-PrimeOperationJournal -OperationPlan $Plan -ResumePolicy ReinspectRequired
    $preparedJournal = $journal
    $journal = Add-PrimeOperationCheckpoint $journal OperationStarted
    $startedJournal = $journal
    if ($CancellationToken.IsCancellationRequested) {
        return New-PrimeCaptureCancellationResult `
            -Plan $Plan `
            -Journal $journal `
            -JournalRoot $journalRoot
    }
    try {
        $journal = Add-PrimeOperationCheckpoint $journal MutationStarted -MutationSequence 1
        [void][IO.Directory]::CreateDirectory((Join-Path $Plan.Parameters.Output.StagingPath 'images'))
        [void][IO.Directory]::CreateDirectory($journalRoot)
        [void](Save-PrimeCaptureJournalState -Journal $preparedJournal -JournalRoot $journalRoot)
        [void](Save-PrimeCaptureJournalState -Journal $startedJournal -JournalRoot $journalRoot)
        [void](Save-PrimeCaptureJournalState -Journal $journal -JournalRoot $journalRoot)
        Write-PrimeCaptureJson (Join-Path $Plan.Parameters.Output.StagingPath '.capture-operation.json') ([pscustomobject]@{ OperationId = [string]$Plan.OperationId; PlanFingerprint = Get-PrimeOperationPlanFingerprint $Plan })
        $journal = Add-PrimeOperationCheckpoint $journal MutationCompleted -MutationSequence 1
        [void](Save-PrimeCaptureJournalState -Journal $journal -JournalRoot $journalRoot)
        if ($CancellationToken.IsCancellationRequested) {
            return New-PrimeCaptureCancellationResult -Plan $Plan -Journal $journal -JournalRoot $journalRoot
        }

        $journal = Add-PrimeOperationCheckpoint $journal MutationStarted -MutationSequence 2
        [void](Save-PrimeCaptureJournalState -Journal $journal -JournalRoot $journalRoot)
        $capture = Invoke-PrimeImagingOperation -OperationId $Plan.OperationId -OperationType CaptureOfflineWindows -ProviderId $Plan.ProviderId -IsMutating $true -Providers $Providers -Parameters @{ SourceRoot = [string]$Plan.Parameters.Source.RootPath; ImagePath = [string]$Plan.Parameters.Output.ImagePath; ImageName = [string]$Plan.Parameters.FriendlyName; Compression = [string]$Plan.Parameters.Compression; ScratchDirectory = (Join-Path $Plan.Parameters.Output.StagingPath '.scratch'); LogPath = (Join-Path $Plan.Parameters.Output.StagingPath 'capture-dism.log') }
        if ($capture.Status -ne 'Succeeded') { throw $capture.Errors[0].TechnicalDetails }
        if ($CancellationToken.IsCancellationRequested) {
            return New-PrimeCaptureCancellationResult -Plan $Plan -Journal $journal -JournalRoot $journalRoot
        }
        $journal = Add-PrimeOperationCheckpoint $journal MutationCompleted -MutationSequence 2
        [void](Save-PrimeCaptureJournalState -Journal $journal -JournalRoot $journalRoot)

        $journal = Add-PrimeOperationCheckpoint $journal MutationStarted -MutationSequence 3
        [void](Save-PrimeCaptureJournalState -Journal $journal -JournalRoot $journalRoot)
        Write-PrimeCaptureMetadata -Plan $Plan -RuntimeIdentity $RuntimeIdentity -CaptureData $capture.Data
        $journal = Add-PrimeOperationCheckpoint $journal MutationCompleted -MutationSequence 3
        [void](Save-PrimeCaptureJournalState -Journal $journal -JournalRoot $journalRoot)
        $journal = Add-PrimeOperationCheckpoint $journal OperationCompleted
        $latestJournalSnapshot = Save-PrimeCaptureJournalState -Journal $journal -JournalRoot $journalRoot
        $verificationPlan = New-PrimeCaptureVerificationPlan -CapturePlan $Plan
        return New-PrimeOperationResult -OperationId $Plan.OperationId -OperationType CaptureOfflineWindows -Status SucceededWithWarnings -ProviderId $Plan.ProviderId -Data ([pscustomobject]@{ StagingPath = $Plan.Parameters.Output.StagingPath; VerificationPlan = $verificationPlan; Journal = $journal; JournalRoot = $journalRoot; LatestJournalSnapshot = $latestJournalSnapshot }) -Warnings @('Capture is staged and unverified; publication is not authorized.')
    }
    catch {
        $failureMessage = $_.Exception.Message
        $failurePath = Join-Path $Plan.Parameters.Output.StagingPath 'capture-failure.json'
        if (Test-Path -LiteralPath $Plan.Parameters.Output.StagingPath -PathType Container) {
            try {
                Write-PrimeCaptureJson $failurePath ([pscustomobject]@{
                    OperationId = [string]$Plan.OperationId
                    ProviderId = [string]$Plan.ProviderId
                    TechnicalDetails = $failureMessage
                    DismLogPath = Join-Path $Plan.Parameters.Output.StagingPath 'capture-dism.log'
                })
            }
            catch { $failurePath = $null }
        }
        if ($journal.State -eq 'Running') { $journal = Add-PrimeOperationCheckpoint $journal OperationFailed -ErrorCode 'Capture.ExecutionFailed' }
        $latestJournalSnapshot = $null
        if (Test-Path -LiteralPath $journalRoot -PathType Container) {
            try {
                $latestJournalSnapshot = Save-PrimeCaptureJournalState -Journal $journal -JournalRoot $journalRoot
            }
            catch {
                $latestJournalSnapshot = $null
            }
        }
        return New-PrimeOperationResult -OperationId $Plan.OperationId -OperationType CaptureOfflineWindows -Status Failed -ProviderId $Plan.ProviderId -Data ([pscustomobject]@{ StagingPath = $Plan.Parameters.Output.StagingPath; PreservedForInspection = (Test-Path $Plan.Parameters.Output.StagingPath); Journal = $journal; JournalRoot = $(if ($latestJournalSnapshot) { $journalRoot } else { $null }); LatestJournalSnapshot = $latestJournalSnapshot }) -Errors @((New-PrimeOperationError -Code 'Capture.ExecutionFailed' -Category Imaging -Stage CaptureOfflineWindows -Message 'Offline capture failed; owned staging was preserved for inspection.' -TechnicalDetails $failureMessage -ProviderId $Plan.ProviderId))
    }
}

Export-ModuleMember -Function 'Invoke-PrimeOfflineCapture'
