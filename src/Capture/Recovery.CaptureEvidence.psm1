#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'Core/Progress/Recovery.Progress.psd1') -ErrorAction Stop

$srcRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $srcRoot 'Core/Operations/Recovery.Core.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Core/Confirmation/Recovery.Confirmation.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Core/Journaling/Recovery.Journaling.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Imaging/Engine/Recovery.Imaging.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Capture/Recovery.CaptureVerification.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Repositories/Recovery.RepositoryLifecycle.psd1') -ErrorAction Stop

function Get-RecoveryCaptureEvidenceProperty {
    param (
        [Parameter(Mandatory)][object]$InputObject,
        [Parameter(Mandatory)][string]$Name
    )

    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return $property.Value
}

function Get-RecoveryCaptureEvidenceSha256 {
    param([Parameter(Mandatory)][string]$LiteralPath)
    return Get-RecoveryFileSha256 -LiteralPath $LiteralPath -Activity 'Recording evidence / SHA-256:'
}

function Get-RecoveryCaptureEvidenceObjectFingerprint {
    param ([Parameter(Mandatory)][object]$InputObject)

    $json = $InputObject | ConvertTo-Json -Depth 24 -Compress
    $algorithm = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes($json)
        return ([BitConverter]::ToString(
                $algorithm.ComputeHash($bytes)
            )).Replace('-', '').ToLowerInvariant()
    }
    finally {
        $algorithm.Dispose()
    }
}

function Write-RecoveryCaptureEvidenceJson {
    param (
        [Parameter(Mandatory)][string]$LiteralPath,
        [Parameter(Mandatory)][object]$Value,
        [switch]$CreateNew
    )

    $json = $Value | ConvertTo-Json -Depth 24
    $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes(
        $json + [Environment]::NewLine
    )
    $mode = if ($CreateNew) { [IO.FileMode]::CreateNew } else { [IO.FileMode]::Create }
    $stream = $null
    try {
        $stream = [IO.File]::Open(
            $LiteralPath,
            $mode,
            [IO.FileAccess]::Write,
            [IO.FileShare]::None
        )
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush($true)
    }
    finally {
        if ($null -ne $stream) { $stream.Dispose() }
    }
}

function Assert-RecoveryCaptureEvidenceInputs {
    param (
        [Parameter(Mandatory)][object]$VerificationPlan,
        [Parameter(Mandatory)][object]$VerificationResult
    )

    if ($VerificationPlan.SchemaId -ne 'winpe-recovery.operation-plan' -or
            $VerificationPlan.SchemaVersion -ne '1.0' -or
            $VerificationPlan.OperationType -ne 'VerifyCapturedImageSet' -or
            $VerificationPlan.IsMutating) {
        throw 'Evidence persistence requires a supported read-only capture verification plan.'
    }
    if ($VerificationResult.SchemaId -ne 'winpe-recovery.operation-result' -or
            $VerificationResult.SchemaVersion -ne '1.0' -or
            $VerificationResult.OperationType -ne 'VerifyCapturedImageSet' -or
            $VerificationResult.Status -notin @('Succeeded', 'SucceededWithWarnings') -or
            -not [bool]$VerificationResult.Data.Passed) {
        throw 'Evidence persistence requires a successful capture verification result.'
    }
    $report = $VerificationResult.Data
    if ([string]$report.SchemaId -ne 'winpe-recovery.capture-verification-report' -or
            [string]$report.SchemaVersion -ne '1.0' -or
            [string]$report.OperationId -ne [string]$VerificationPlan.OperationId -or
            [string]$report.CaptureOperationId -ne
                [string]$VerificationPlan.Parameters.CaptureOperationId -or
            [string]$report.CapturePlanFingerprint -ne
                [string]$VerificationPlan.Parameters.CapturePlanFingerprint -or
            [string]$report.ImageSetId -ne
                [string]$VerificationPlan.Parameters.ImageSetId -or
            $null -eq $report.ProposedEvidence) {
        throw 'The verification report does not match its exact verification plan.'
    }
    $manifest = $report.ProposedEvidence.Manifest
    $checksums = $report.ProposedEvidence.Checksums
    if ([string]$manifest.SchemaId -ne 'winpe-recovery.image-set-manifest' -or
            [string]$manifest.SchemaVersion -ne '1.0' -or
            [string]$manifest.ImageSetId -ne [string]$report.ImageSetId -or
            [string]$manifest.VerificationStatus -ne 'Passed' -or
            [string]$checksums.SchemaId -ne 'winpe-recovery.image-set-checksums' -or
            [string]$checksums.SchemaVersion -ne '1.0' -or
            [string]$checksums.ImageSetId -ne [string]$report.ImageSetId -or
            [string]$checksums.Algorithm -ne 'SHA-256') {
        throw 'The verification result does not contain valid proposed evidence documents.'
    }
    $checksumFiles = @($checksums.Files)
    if ($null -ne $manifest.PSObject.Properties['VerifiedAtUtc'] -and
        [string]$manifest.VerifiedAtUtc -cne [string]$report.VerifiedAtUtc) {
        throw 'The saved verification date does not match the verification report.'
    }
    if ($checksumFiles.Count -ne 1 -or
            [string]$checksumFiles[0].Path -ne [string]$report.Image.Path -or
            [UInt64]$checksumFiles[0].SizeBytes -ne [UInt64]$report.Image.SizeBytes -or
            [string]$checksumFiles[0].Sha256 -ne [string]$report.Image.Sha256) {
        throw 'The proposed checksum evidence does not match the verified image.'
    }
}

function Assert-RecoveryCaptureEvidenceState {
    param (
        [Parameter(Mandatory)][object]$VerificationPlan,
        [Parameter(Mandatory)][object]$VerificationResult,
        [switch]$AllowMatchingChecksums
    )

    $stagingPath = [IO.Path]::GetFullPath(
        [string]$VerificationPlan.Parameters.StagingPath
    )
    $manifestPath = Join-Path $stagingPath 'manifest.json'
    $checksumsPath = Join-Path $stagingPath 'checksums.json'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        throw 'The staged capture manifest is missing.'
    }
    $manifest = Get-Content -LiteralPath $manifestPath -Raw -ErrorAction Stop |
        ConvertFrom-Json -ErrorAction Stop
    if ([string]$manifest.VerificationStatus -ne 'NotRun') {
        throw 'The staged capture is not in the expected unverified state.'
    }
    if ([string]$manifest.ImageSetId -ne
            [string]$VerificationPlan.Parameters.ImageSetId) {
        throw 'The staged capture identity changed after verification.'
    }
    $expectedManifest = $VerificationResult.Data.ProposedEvidence.Manifest |
        ConvertTo-Json -Depth 24 | ConvertFrom-Json
    $expectedManifest.VerificationStatus = 'NotRun'
    if ($null -eq $manifest.PSObject.Properties['VerifiedAtUtc']) {
        $expectedManifest.PSObject.Properties.Remove('VerifiedAtUtc')
    } else {
        $expectedManifest | Add-Member -NotePropertyName VerifiedAtUtc -NotePropertyValue $manifest.VerifiedAtUtc -Force
    }
    if ((Get-RecoveryCaptureEvidenceObjectFingerprint $manifest) -ne
            (Get-RecoveryCaptureEvidenceObjectFingerprint $expectedManifest)) {
        throw 'The staged capture manifest changed after verification.'
    }

    $imagePath = [IO.Path]::GetFullPath(
        [string]$VerificationPlan.Parameters.ImagePath
    )
    if (-not (Test-Path -LiteralPath $imagePath -PathType Leaf) -or
            (Get-RecoveryCaptureEvidenceSha256 $imagePath) -ne
                [string]$VerificationResult.Data.Image.Sha256) {
        throw 'The staged WIM changed after verification.'
    }
    if (Test-Path -LiteralPath $checksumsPath) {
        if (-not $AllowMatchingChecksums) {
            throw 'Verification checksums already exist in staging.'
        }
        $currentChecksums = Get-Content -LiteralPath $checksumsPath -Raw |
            ConvertFrom-Json -ErrorAction Stop
        if ((Get-RecoveryCaptureEvidenceObjectFingerprint $currentChecksums) -ne
                (Get-RecoveryCaptureEvidenceObjectFingerprint `
                    $VerificationResult.Data.ProposedEvidence.Checksums)) {
            throw 'Existing verification checksums do not match the verified image.'
        }
    }
}

function New-RecoveryCaptureEvidencePersistencePlan {
    <#
    .SYNOPSIS
    Plans persistence of exact, successful read-only capture evidence.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$VerificationPlan,
        [Parameter(Mandatory)][object]$VerificationResult,
        [Guid]$OperationId = [Guid]::NewGuid()
    )

    Assert-RecoveryCaptureEvidenceInputs $VerificationPlan $VerificationResult
    Assert-RecoveryCaptureEvidenceState $VerificationPlan $VerificationResult
    if ($OperationId -eq [Guid]::Empty) {
        throw 'Evidence persistence operation identity must be a non-empty UUID.'
    }
    $stagingPath = [IO.Path]::GetFullPath(
        [string]$VerificationPlan.Parameters.StagingPath
    )
    $manifestPath = Join-Path $stagingPath 'manifest.json'
    $checksumsPath = Join-Path $stagingPath 'checksums.json'
    $parameters = @{
        VerificationPlan = $VerificationPlan
        VerificationPlanFingerprint = Get-RecoveryOperationPlanFingerprint $VerificationPlan
        VerificationReportFingerprint = Get-RecoveryCaptureEvidenceObjectFingerprint `
            $VerificationResult.Data
        VerificationResult = $VerificationResult
        CaptureOperationId = $VerificationPlan.Parameters.CaptureOperationId
        ImageSetId = $VerificationPlan.Parameters.ImageSetId
        RepositoryId = $VerificationPlan.Parameters.RepositoryId
        RepositoryPath = $VerificationPlan.Parameters.RepositoryPath
        StagingPath = $stagingPath
        ImagePath = $VerificationPlan.Parameters.ImagePath
        ExpectedImageSha256 = $VerificationResult.Data.Image.Sha256
        ExpectedManifestSha256 = Get-RecoveryCaptureEvidenceSha256 $manifestPath
        ChecksumsPath = $checksumsPath
        ManifestPath = $manifestPath
        ProposedEvidence = $VerificationResult.Data.ProposedEvidence
        RequiredConfirmation = 'RECORD VERIFICATION ' +
            [string]$VerificationPlan.Parameters.ImageSetId
        PublishAfterPersistence = $false
    }
    return New-RecoveryOperationPlan `
        -OperationId $OperationId `
        -OperationType RecordCaptureVerification `
        -IsMutating $true `
        -ProviderId builtin.capture-evidence `
        -Parameters $parameters `
        -PlannedMutations @(
            [pscustomobject][ordered]@{
                Sequence = 1
                Action = 'WriteVerificationChecksums'
                Source = [string]$VerificationPlan.Parameters.ImagePath
                Target = $checksumsPath
            }
            [pscustomobject][ordered]@{
                Sequence = 2
                Action = 'RecordVerificationPassed'
                Source = $manifestPath
                Target = $manifestPath
            }
        ) `
        -Warnings @(
            'This plan records verification evidence but does not publish the Image Set.'
            'A failed write leaves staging unpublished for explicit inspection.'
        )
}

function Assert-RecoveryCaptureEvidencePlan {
    param ([Parameter(Mandatory)][object]$Plan)

    if ($Plan.SchemaId -ne 'winpe-recovery.operation-plan' -or
            $Plan.SchemaVersion -ne '1.0' -or
            $Plan.OperationType -ne 'RecordCaptureVerification' -or
            -not $Plan.IsMutating -or
            $Plan.ProviderId -ne 'builtin.capture-evidence' -or
            @($Plan.PlannedMutations).Count -ne 2) {
        throw 'Evidence persistence requires a supported two-stage mutating plan.'
    }
    if ((Get-RecoveryOperationPlanFingerprint $Plan.Parameters.VerificationPlan) -ne
            [string]$Plan.Parameters.VerificationPlanFingerprint -or
            (Get-RecoveryCaptureEvidenceObjectFingerprint `
                $Plan.Parameters.VerificationResult.Data) -ne
                [string]$Plan.Parameters.VerificationReportFingerprint) {
        throw 'Embedded verification custody does not match the evidence plan.'
    }
}

function Invoke-RecoveryCaptureEvidencePersistence {
    <#
    .SYNOPSIS
    Persists exact verification evidence after confirmation and revalidation.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param (
        [Parameter(Mandatory)][object]$Plan,
        [Parameter(Mandatory)][object]$Challenge,
        [Parameter(Mandatory)][Guid]$ConfirmedPlanId,
        [Parameter(Mandatory)][AllowEmptyString()][string]$ConfirmationText,
        [object[]]$Providers = @(Get-RecoveryImagingProviders)
    )

    Assert-RecoveryCaptureEvidencePlan $Plan
    [void](Test-RecoveryOperationConfirmation `
        -OperationPlan $Plan `
        -Challenge $Challenge `
        -ConfirmedPlanId $ConfirmedPlanId `
        -ConfirmationText $ConfirmationText)
    $freshVerification = Test-RecoveryCapturedImageSet `
        -Plan $Plan.Parameters.VerificationPlan `
        -Providers $Providers
    if ($freshVerification.Status -notin @('Succeeded', 'SucceededWithWarnings') -or
            -not $freshVerification.Data.Passed -or
            [string]$freshVerification.Data.Image.Sha256 -ne
                [string]$Plan.Parameters.ExpectedImageSha256) {
        throw 'Fresh capture verification did not match the confirmed evidence plan.'
    }
    Assert-RecoveryCaptureEvidenceInputs `
        $Plan.Parameters.VerificationPlan `
        $freshVerification
    Assert-RecoveryCaptureEvidenceState `
        $Plan.Parameters.VerificationPlan `
        $freshVerification
    if ((Get-RecoveryCaptureEvidenceSha256 $Plan.Parameters.ManifestPath) -ne
            [string]$Plan.Parameters.ExpectedManifestSha256) {
        throw 'The capture manifest changed after evidence planning.'
    }
    if (-not $PSCmdlet.ShouldProcess(
            $Plan.Parameters.StagingPath,
            'Persist confirmed capture verification evidence')) {
        return [pscustomobject]@{
            OperationId = $Plan.OperationId
            Status = 'WhatIf'
        }
    }

    $journal = New-RecoveryOperationJournal `
        -OperationPlan $Plan `
        -ResumePolicy ReinspectRequired
    $journal = Add-RecoveryOperationCheckpoint $journal OperationStarted
    try {
        $journal = Add-RecoveryOperationCheckpoint `
            $journal MutationStarted -MutationSequence 1
        Write-RecoveryCaptureEvidenceJson `
            -LiteralPath $Plan.Parameters.ChecksumsPath `
            -Value $freshVerification.Data.ProposedEvidence.Checksums `
            -CreateNew
        $journal = Add-RecoveryOperationCheckpoint `
            $journal MutationCompleted -MutationSequence 1

        $journal = Add-RecoveryOperationCheckpoint `
            $journal MutationStarted -MutationSequence 2
        Write-RecoveryCaptureEvidenceJson `
            -LiteralPath $Plan.Parameters.ManifestPath `
            -Value $freshVerification.Data.ProposedEvidence.Manifest
        $journal = Add-RecoveryOperationCheckpoint `
            $journal MutationCompleted -MutationSequence 2
        $journal = Add-RecoveryOperationCheckpoint $journal OperationCompleted

        $publicationPlan = New-RecoveryImageSetPublicationPlan `
            -RepositoryPath $Plan.Parameters.RepositoryPath `
            -StagingOperationId $Plan.Parameters.CaptureOperationId
        return New-RecoveryOperationResult `
            -OperationId $Plan.OperationId `
            -OperationType RecordCaptureVerification `
            -Status SucceededWithWarnings `
            -ProviderId builtin.capture-evidence `
            -Data ([pscustomobject][ordered]@{
                StagingPath = $Plan.Parameters.StagingPath
                PublicationPlan = $publicationPlan
                Journal = $journal
            }) `
            -Warnings @('Verification evidence is recorded; publication still requires separate confirmation.')
    }
    catch {
        if ($journal.State -eq 'Running') {
            $journal = Add-RecoveryOperationCheckpoint `
                $journal OperationFailed `
                -ErrorCode 'Capture.EvidencePersistenceFailed'
        }
        return New-RecoveryOperationResult `
            -OperationId $Plan.OperationId `
            -OperationType RecordCaptureVerification `
            -Status Failed `
            -ProviderId builtin.capture-evidence `
            -Data ([pscustomobject][ordered]@{
                StagingPath = $Plan.Parameters.StagingPath
                PreservedForInspection = $true
                Journal = $journal
            }) `
            -Errors @((New-RecoveryOperationError `
                -Code Capture.EvidencePersistenceFailed `
                -Category Integrity `
                -Stage RecordCaptureVerification `
                -Message 'Verification evidence could not be fully persisted; staging remains unpublished.' `
                -TechnicalDetails $_.Exception.Message `
                -ProviderId builtin.capture-evidence `
                -SuggestedAction 'Inspect the staged manifest and checksums before creating a new plan.'))
    }
}

Export-ModuleMember -Function @(
    'Invoke-RecoveryCaptureEvidencePersistence'
    'New-RecoveryCaptureEvidencePersistencePlan'
)
