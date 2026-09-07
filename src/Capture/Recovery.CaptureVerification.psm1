#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$srcRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $srcRoot 'Core/Time/Recovery.Time.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Core/Operations/Recovery.Core.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Imaging/Engine/Recovery.Imaging.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Repositories/Recovery.Repositories.psd1') -ErrorAction Stop

function Get-RecoveryCaptureVerificationProperty {
    param (
        [Parameter(Mandatory)][object]$InputObject,
        [Parameter(Mandatory)][string]$Name
    )

    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) {
        return $null
    }
    return $property.Value
}

function Resolve-RecoveryCaptureVerificationPath {
    param ([Parameter(Mandatory)][string]$Path)

    $expanded = [Environment]::ExpandEnvironmentVariables($Path)
    if (-not [IO.Path]::IsPathRooted($expanded)) {
        $expanded = Join-Path (Get-Location).ProviderPath $expanded
    }
    return [IO.Path]::GetFullPath($expanded)
}

function Test-RecoveryCaptureVerificationPathWithin {
    param (
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Directory
    )

    $resolvedPath = [IO.Path]::GetFullPath($Path)
    $resolvedDirectory = [IO.Path]::GetFullPath($Directory).TrimEnd(
        [IO.Path]::DirectorySeparatorChar,
        [IO.Path]::AltDirectorySeparatorChar
    )
    return $resolvedPath.StartsWith(
        $resolvedDirectory + [IO.Path]::DirectorySeparatorChar,
        [StringComparison]::OrdinalIgnoreCase
    )
}

function Get-RecoveryCaptureVerificationSha256 {
    param ([Parameter(Mandatory)][string]$LiteralPath)

    $stream = $null
    $algorithm = $null
    try {
        $stream = [IO.File]::OpenRead($LiteralPath)
        $algorithm = [Security.Cryptography.SHA256]::Create()
        $bytes = $algorithm.ComputeHash($stream)
        return ([BitConverter]::ToString($bytes)).Replace('-', '').ToLowerInvariant()
    }
    finally {
        if ($null -ne $algorithm) { $algorithm.Dispose() }
        if ($null -ne $stream) { $stream.Dispose() }
    }
}

function Read-RecoveryCaptureVerificationJson {
    param ([Parameter(Mandatory)][string]$LiteralPath)

    return Get-Content -LiteralPath $LiteralPath -Raw -ErrorAction Stop |
        ConvertFrom-Json -ErrorAction Stop
}

function Assert-RecoveryCaptureVerificationPlan {
    param ([Parameter(Mandatory)][object]$Plan)

    if ((Get-RecoveryCaptureVerificationProperty $Plan 'SchemaId') -ne
            'winpe-recovery.operation-plan' -or
            (Get-RecoveryCaptureVerificationProperty $Plan 'SchemaVersion') -ne '1.0' -or
            (Get-RecoveryCaptureVerificationProperty $Plan 'OperationType') -ne
                'VerifyCapturedImageSet' -or
            [bool](Get-RecoveryCaptureVerificationProperty $Plan 'IsMutating') -or
            @(Get-RecoveryCaptureVerificationProperty $Plan 'PlannedMutations').Count -ne 0) {
        throw 'Capture verification requires a supported read-only verification plan.'
    }

    $parameters = Get-RecoveryCaptureVerificationProperty $Plan 'Parameters'
    foreach ($name in @(
            'CaptureOperationId', 'CapturePlanFingerprint', 'CaptureType', 'ImageSetId',
            'RepositoryId', 'RepositoryPath', 'StagingPath', 'ImagePath',
            'Format', 'ExpectedImageIndex', 'ExpectedSourcePartitionStableId',
            'ExpectedSourceSizeBytes'
        )) {
        if ($null -eq (Get-RecoveryCaptureVerificationProperty $parameters $name) -or
                [string]::IsNullOrWhiteSpace([string](
                    Get-RecoveryCaptureVerificationProperty $parameters $name))) {
            throw "Capture verification plan is missing '$name'."
        }
    }
    if ([string](Get-RecoveryCaptureVerificationProperty $parameters 'Format') -ne 'WIM' -or
            [IO.Path]::GetExtension([string](
                Get-RecoveryCaptureVerificationProperty $parameters 'ImagePath')) -ine '.wim') {
        throw 'Capture verification currently supports only a planned single-WIM image.'
    }
    if ([string](Get-RecoveryCaptureVerificationProperty `
                $parameters 'CaptureType') -ne 'WindowsVolumeCapture') {
        throw 'Initial capture verification supports only WindowsVolumeCapture plans.'
    }
    if ([string](Get-RecoveryCaptureVerificationProperty `
                $parameters 'CapturePlanFingerprint') -notmatch '^[a-fA-F0-9]{64}$') {
        throw 'Capture verification requires the exact capture-plan fingerprint.'
    }
}

function New-RecoveryCaptureVerificationCheck {
    param (
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][bool]$Passed,
        [Parameter(Mandatory)][string]$Detail
    )

    return [pscustomobject][ordered]@{
        Name = $Name
        Passed = $Passed
        Detail = $Detail
    }
}

function New-RecoveryCaptureVerificationFailure {
    param (
        [Parameter(Mandatory)][object]$Plan,
        [Parameter(Mandatory)][object[]]$Checks,
        [Parameter(Mandatory)][string]$Code,
        [Parameter(Mandatory)][string]$Message,
        [Parameter(Mandatory)][string]$TechnicalDetails
    )

    $report = [pscustomobject][ordered]@{
        SchemaId = 'winpe-recovery.capture-verification-report'
        SchemaVersion = '1.0'
        OperationId = [string]$Plan.OperationId
        CaptureOperationId = [string]$Plan.Parameters.CaptureOperationId
        CapturePlanFingerprint = [string]$Plan.Parameters.CapturePlanFingerprint
        ImageSetId = [string]$Plan.Parameters.ImageSetId
        VerifiedAtUtc = Get-RecoveryUtcNow
        Passed = $false
        Checks = @($Checks)
        Image = $null
        ProposedEvidence = $null
    }
    $errorRecord = New-RecoveryOperationError `
        -Code $Code `
        -Category Validation `
        -Stage VerifyCapturedImageSet `
        -Message $Message `
        -TechnicalDetails $TechnicalDetails `
        -ProviderId $Plan.ProviderId `
        -SuggestedAction 'Inspect the preserved staging directory; do not publish it.'
    return New-RecoveryOperationResult `
        -OperationId $Plan.OperationId `
        -OperationType VerifyCapturedImageSet `
        -Status Failed `
        -ProviderId $Plan.ProviderId `
        -Data $report `
        -Errors @($errorRecord)
}

function Test-RecoveryCapturedImageSet {
    <#
    .SYNOPSIS
    Verifies one explicitly planned staged WIM without changing staging.

    .DESCRIPTION
    Revalidates repository and capture-plan custody, validates the staged
    metadata, hashes the exact image, and delegates WIM inspection to the
    provider fixed by the plan. A successful result contains proposed
    checksums and manifest evidence but does not persist or publish them.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$Plan,
        [object[]]$Providers = @(Get-RecoveryImagingProviders)
    )

    Assert-RecoveryCaptureVerificationPlan $Plan
    $checks = New-Object System.Collections.Generic.List[object]
    $parameters = $Plan.Parameters

    try {
        $repositoryPath = Resolve-RecoveryCaptureVerificationPath `
            ([string]$parameters.RepositoryPath)
        $stagingPath = Resolve-RecoveryCaptureVerificationPath `
            ([string]$parameters.StagingPath)
        $imagePath = Resolve-RecoveryCaptureVerificationPath `
            ([string]$parameters.ImagePath)
        $expectedStaging = Join-Path `
            (Join-Path $repositoryPath '.staging') `
            ([string]$parameters.CaptureOperationId)
        if (-not $stagingPath.Equals(
                [IO.Path]::GetFullPath($expectedStaging),
                [StringComparison]::OrdinalIgnoreCase) -or
                -not (Test-RecoveryCaptureVerificationPathWithin `
                    -Path $imagePath `
                    -Directory (Join-Path $stagingPath 'images'))) {
            throw 'Verification paths do not match the exact repository staging contract.'
        }

        $repositories = @(Find-RecoveryImageRepository -SearchRoot $repositoryPath)
        if ($repositories.Count -ne 1 -or $repositories[0].State -ne 'Available' -or
                -not ([string]$repositories[0].RepositoryId).Equals(
                    [string]$parameters.RepositoryId,
                    [StringComparison]::OrdinalIgnoreCase)) {
            throw 'The explicit repository identity or state does not match the verification plan.'
        }
        $checks.Add((New-RecoveryCaptureVerificationCheck `
                    -Name RepositoryIdentity -Passed $true `
                    -Detail 'The explicit repository UUID and staging path match the plan.'))

        if (-not (Test-Path -LiteralPath $stagingPath -PathType Container)) {
            throw "Capture staging directory was not found: $stagingPath"
        }
        $stagingItem = Get-Item -LiteralPath $stagingPath -ErrorAction Stop
        if (($stagingItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'Capture staging directory must not be a reparse point.'
        }

        $markerPath = Join-Path $stagingPath '.capture-operation.json'
        $marker = Read-RecoveryCaptureVerificationJson $markerPath
        if ([string](Get-RecoveryCaptureVerificationProperty $marker 'OperationId') -ne
                [string]$parameters.CaptureOperationId -or
                -not ([string](Get-RecoveryCaptureVerificationProperty `
                        $marker 'PlanFingerprint')).Equals(
                    [string]$parameters.CapturePlanFingerprint,
                    [StringComparison]::OrdinalIgnoreCase)) {
            throw 'Capture staging ownership does not match the planned operation and fingerprint.'
        }
        $checks.Add((New-RecoveryCaptureVerificationCheck `
                    -Name CapturePlanCustody -Passed $true `
                    -Detail 'The staging marker matches the exact capture operation and plan fingerprint.'))

        $manifest = Read-RecoveryCaptureVerificationJson `
            (Join-Path $stagingPath 'manifest.json')
        $metadata = Read-RecoveryCaptureVerificationJson `
            (Join-Path $stagingPath 'metadata.json')
        $layout = Read-RecoveryCaptureVerificationJson `
            (Join-Path $stagingPath 'layout.json')
        foreach ($contract in @(
                @{ Document = $manifest; Id = 'winpe-recovery.image-set-manifest' }
                @{ Document = $metadata; Id = 'winpe-recovery.image-set-metadata' }
                @{ Document = $layout; Id = 'winpe-recovery.image-set-layout' }
            )) {
            if ((Get-RecoveryCaptureVerificationProperty `
                        $contract.Document 'SchemaId') -ne $contract.Id -or
                    (Get-RecoveryCaptureVerificationProperty `
                        $contract.Document 'SchemaVersion') -ne '1.0' -or
                    [string](Get-RecoveryCaptureVerificationProperty `
                        $contract.Document 'ImageSetId') -ne
                        [string]$parameters.ImageSetId) {
                throw "Staged document does not match its contract: $($contract.Id)"
            }
        }
        $provenance = Get-RecoveryCaptureVerificationProperty $manifest 'Provenance'
        if ([string](Get-RecoveryCaptureVerificationProperty `
                    $provenance 'OperationId') -ne [string]$parameters.CaptureOperationId -or
                [string](Get-RecoveryCaptureVerificationProperty `
                    $provenance 'ProviderId') -ne [string]$Plan.ProviderId -or
                [string](Get-RecoveryCaptureVerificationProperty `
                    $manifest 'CaptureType') -ne [string]$parameters.CaptureType -or
                [string](Get-RecoveryCaptureVerificationProperty `
                    $manifest 'VerificationStatus') -ne 'NotRun') {
            throw 'The staged manifest provenance or pre-verification state is invalid.'
        }
        if ([string]::IsNullOrWhiteSpace([string](
                    Get-RecoveryCaptureVerificationProperty $metadata 'FriendlyName')) -or
                [string](Get-RecoveryCaptureVerificationProperty `
                    $layout 'LayoutKind') -ne 'WindowsVolume') {
            throw 'The staged metadata or Windows-volume layout is invalid.'
        }
        $layoutPartitions = @(Get-RecoveryCaptureVerificationProperty `
                $layout 'Partitions')
        if ($layoutPartitions.Count -ne 1 -or
                [string](Get-RecoveryCaptureVerificationProperty `
                    $layoutPartitions[0] 'HistoricalGuid') -ne
                    [string]$parameters.ExpectedSourcePartitionStableId -or
                [UInt64](Get-RecoveryCaptureVerificationProperty `
                    $layoutPartitions[0] 'SizeBytes') -ne
                    [UInt64]$parameters.ExpectedSourceSizeBytes) {
            throw 'The staged layout does not match the captured source identity and size.'
        }
        $checks.Add((New-RecoveryCaptureVerificationCheck `
                    -Name MetadataContracts -Passed $true `
                    -Detail 'Manifest, metadata, layout, identity, and pre-verification state are valid.'))

        $images = @(Get-RecoveryCaptureVerificationProperty $manifest 'Images')
        if ($images.Count -ne 1) {
            throw 'Initial verification supports exactly one staged WIM image.'
        }
        $image = $images[0]
        $relativePath = ([string](Get-RecoveryCaptureVerificationProperty `
                    $image 'Path')) -replace '\\', '/'
        $declaredPath = Resolve-RecoveryCaptureVerificationPath `
            (Join-Path $stagingPath $relativePath)
        if (-not $declaredPath.Equals($imagePath, [StringComparison]::OrdinalIgnoreCase) -or
                [string](Get-RecoveryCaptureVerificationProperty $image 'Format') -ne 'WIM' -or
                [int](Get-RecoveryCaptureVerificationProperty $image 'ImageIndex') -ne
                    [int]$parameters.ExpectedImageIndex) {
            throw 'The staged image declaration does not match the verification plan.'
        }
        if (-not (Test-Path -LiteralPath $imagePath -PathType Leaf)) {
            throw "Staged WIM was not found: $imagePath"
        }
        $imageItem = Get-Item -LiteralPath $imagePath -ErrorAction Stop
        if (($imageItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'The staged WIM must not be a reparse point.'
        }
        if ([UInt64]$imageItem.Length -ne
                [UInt64](Get-RecoveryCaptureVerificationProperty $image 'SizeBytes')) {
            throw 'The staged WIM size does not match the capture manifest.'
        }
        $checks.Add((New-RecoveryCaptureVerificationCheck `
                    -Name ImageBinding -Passed $true `
                    -Detail 'The exact single-WIM path, index, and captured size match the plan and manifest.'))

        $inspection = Invoke-RecoveryImagingOperation `
            -OperationId $Plan.OperationId `
            -OperationType InspectWim `
            -ProviderId $Plan.ProviderId `
            -Providers $Providers `
            -Parameters @{ ImagePath = $imagePath }
        if ($inspection.Status -ne 'Succeeded') {
            $detail = if (@($inspection.Errors).Count -gt 0) {
                [string]$inspection.Errors[0].TechnicalDetails
            }
            else { 'The planned provider did not return WIM metadata.' }
            throw "WIM inspection failed: $detail"
        }
        $inspectedImages = @($inspection.Data.Images)
        if ($inspectedImages.Count -ne 1 -or
                [int]$inspectedImages[0].ImageIndex -ne
                    [int]$parameters.ExpectedImageIndex) {
            throw 'WIM inspection did not return exactly the expected image index.'
        }
        $checks.Add((New-RecoveryCaptureVerificationCheck `
                    -Name WimInspection -Passed $true `
                    -Detail "Provider '$($inspection.ProviderId)' opened the WIM and returned the expected index."))

        $sha256 = Get-RecoveryCaptureVerificationSha256 -LiteralPath $imagePath
        $checks.Add((New-RecoveryCaptureVerificationCheck `
                    -Name ImageSha256 -Passed $true `
                    -Detail "SHA-256 $sha256"))

        $proposedManifest = $manifest | ConvertTo-Json -Depth 20 | ConvertFrom-Json
        $proposedManifest.VerificationStatus = 'Passed'
        $checksums = [pscustomobject][ordered]@{
            SchemaId = 'winpe-recovery.image-set-checksums'
            SchemaVersion = '1.0'
            ImageSetId = [string]$parameters.ImageSetId
            Algorithm = 'SHA-256'
            Files = @([pscustomobject][ordered]@{
                    Path = $relativePath
                    SizeBytes = [UInt64]$imageItem.Length
                    Sha256 = $sha256
                })
        }
        $report = [pscustomobject][ordered]@{
            SchemaId = 'winpe-recovery.capture-verification-report'
            SchemaVersion = '1.0'
            OperationId = [string]$Plan.OperationId
            CaptureOperationId = [string]$parameters.CaptureOperationId
            CapturePlanFingerprint = [string]$parameters.CapturePlanFingerprint
            ImageSetId = [string]$parameters.ImageSetId
            VerifiedAtUtc = Get-RecoveryUtcNow
            Passed = $true
            Checks = $checks.ToArray()
            Image = [pscustomobject][ordered]@{
                Path = $relativePath
                SizeBytes = [UInt64]$imageItem.Length
                Sha256 = $sha256
                ImageIndex = [int]$parameters.ExpectedImageIndex
                ProviderId = [string]$inspection.ProviderId
                Metadata = @($inspectedImages)
            }
            ProposedEvidence = [pscustomobject][ordered]@{
                Manifest = $proposedManifest
                Checksums = $checksums
            }
        }
        return New-RecoveryOperationResult `
            -OperationId $Plan.OperationId `
            -OperationType VerifyCapturedImageSet `
            -Status SucceededWithWarnings `
            -ProviderId $inspection.ProviderId `
            -Data $report `
            -Warnings @(
                'Verification passed, but evidence was not persisted and publication remains unauthorized.'
            )
    }
    catch {
        $checks.Add((New-RecoveryCaptureVerificationCheck `
                    -Name VerificationFailure -Passed $false `
                    -Detail $_.Exception.Message))
        return New-RecoveryCaptureVerificationFailure `
            -Plan $Plan `
            -Checks $checks.ToArray() `
            -Code 'Capture.VerificationFailed' `
            -Message 'The staged capture did not pass read-only verification.' `
            -TechnicalDetails $_.Exception.Message
    }
}

Export-ModuleMember -Function 'Test-RecoveryCapturedImageSet'
