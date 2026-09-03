#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$sourceRoot = Split-Path -Parent $PSScriptRoot
$coreModule = Join-Path $sourceRoot 'Core/Operations/Recovery.Core.psd1'
$repositoryModule = Join-Path $PSScriptRoot 'Recovery.Repositories.psd1'
Import-Module $coreModule -ErrorAction Stop
Import-Module $repositoryModule -ErrorAction Stop

function Get-RecoveryLifecycleProperty {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$InputObject,

        [Parameter(Mandatory)]
        [string]$Name
    )

    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) {
        return $null
    }
    return $property.Value
}

function Get-RecoveryLifecycleSha256 {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$LiteralPath
    )

    $stream = $null
    $algorithm = $null
    try {
        $stream = [IO.File]::OpenRead($LiteralPath)
        $algorithm = [Security.Cryptography.SHA256]::Create()
        $bytes = $algorithm.ComputeHash($stream)
        return ([BitConverter]::ToString($bytes)).Replace('-', '').ToLowerInvariant()
    }
    finally {
        if ($algorithm) { $algorithm.Dispose() }
        if ($stream) { $stream.Dispose() }
    }
}

function Get-RecoveryLifecycleRepository {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$RepositoryPath
    )

    $repositories = @(Find-RecoveryImageRepository -SearchRoot $RepositoryPath)
    if ($repositories.Count -ne 1) {
        throw "No repository marker was found at the explicit path: $RepositoryPath"
    }
    if ($repositories[0].State -ne 'Available') {
        throw "Repository marker is not usable: $($repositories[0].Reason)"
    }
    return $repositories[0]
}

function Get-RecoveryLifecycleManifest {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$ImageSetPath
    )

    $manifestPath = Join-Path $ImageSetPath 'manifest.json'
    try {
        $document = Get-Content -LiteralPath $manifestPath -Raw -ErrorAction Stop |
            ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        throw "Image Set manifest is unreadable: $manifestPath. $($_.Exception.Message)"
    }

    if ((Get-RecoveryLifecycleProperty $document 'SchemaId') -ne
        'winpe-recovery.image-set-manifest' -or
        (Get-RecoveryLifecycleProperty $document 'SchemaVersion') -ne '1.0') {
        throw 'Image Set manifest schema is unsupported.'
    }

    $imageSetId = [Guid]::Empty
    if (-not [Guid]::TryParse(
            [string](Get-RecoveryLifecycleProperty $document 'ImageSetId'),
            [ref]$imageSetId)) {
        throw 'Image Set manifest does not contain a valid ImageSetId.'
    }

    return $document
}

function Get-RecoveryLifecycleFileSnapshot {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$RootPath
    )

    $resolvedRoot = [IO.Path]::GetFullPath($RootPath)
    if (-not (Test-Path -LiteralPath $resolvedRoot -PathType Container)) {
        throw "Image Set directory was not found: $resolvedRoot"
    }

    $rootItem = Get-Item -LiteralPath $resolvedRoot -ErrorAction Stop
    if (($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Image Set directory must not be a reparse point: $resolvedRoot"
    }

    $prefix = $resolvedRoot.TrimEnd(
        [IO.Path]::DirectorySeparatorChar,
        [IO.Path]::AltDirectorySeparatorChar
    ) + [IO.Path]::DirectorySeparatorChar
    $pending = New-Object 'System.Collections.Generic.Stack[System.IO.DirectoryInfo]'
    $files = New-Object System.Collections.Generic.List[object]
    $pending.Push($rootItem)

    while ($pending.Count -gt 0) {
        $directory = $pending.Pop()
        foreach ($item in @(Get-ChildItem `
                    -LiteralPath $directory.FullName `
                    -Force `
                    -ErrorAction Stop)) {
            if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw "Repository lifecycle refuses reparse points: $($item.FullName)"
            }
            if ($item.PSIsContainer) {
                $pending.Push($item)
                continue
            }

            $relativePath = $item.FullName.Substring($prefix.Length).
                Replace('\', '/')
            $files.Add([pscustomobject][ordered]@{
                    RelativePath = $relativePath
                    SizeBytes = [UInt64]$item.Length
                    Sha256 = Get-RecoveryLifecycleSha256 `
                        -LiteralPath $item.FullName
                })
        }
    }

    return @($files.ToArray() | Sort-Object RelativePath)
}

function Assert-RecoveryLifecycleSnapshot {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$RootPath,

        [Parameter(Mandatory)]
        [object[]]$ExpectedFiles
    )

    $actualFiles = @(Get-RecoveryLifecycleFileSnapshot -RootPath $RootPath)
    if ($actualFiles.Count -ne $ExpectedFiles.Count) {
        throw 'Image Set file list changed after the lifecycle plan was created.'
    }

    for ($index = 0; $index -lt $actualFiles.Count; $index++) {
        $actual = $actualFiles[$index]
        $expected = $ExpectedFiles[$index]
        if ($actual.RelativePath -ne $expected.RelativePath -or
            $actual.SizeBytes -ne [UInt64]$expected.SizeBytes -or
            $actual.Sha256 -ne $expected.Sha256) {
            throw "Image Set content changed after planning: $($actual.RelativePath)"
        }
    }
}

function Assert-RecoveryLifecycleChecksums {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$ImageSetPath,

        [Parameter(Mandatory)]
        [object[]]$Files
    )

    $checksumPath = Join-Path $ImageSetPath 'checksums.json'
    $document = Get-Content -LiteralPath $checksumPath -Raw -ErrorAction Stop |
        ConvertFrom-Json -ErrorAction Stop
    $records = @(Get-RecoveryLifecycleProperty $document 'Files')
    foreach ($record in $records) {
        $relativePath = [string](Get-RecoveryLifecycleProperty $record 'Path')
        $match = @($Files | Where-Object RelativePath -eq $relativePath)
        if ($match.Count -ne 1 -or
            $match[0].Sha256 -ne
                ([string](Get-RecoveryLifecycleProperty $record 'Sha256')).
                    ToLowerInvariant() -or
            $match[0].SizeBytes -ne
                [UInt64](Get-RecoveryLifecycleProperty $record 'SizeBytes')) {
            throw "Recorded checksum does not match staged content: $relativePath"
        }
    }
}

function Get-RecoveryRepositoryLifecycleProvider {
    <#
    .SYNOPSIS
    Describes the built-in repository filesystem lifecycle capabilities.
    #>
    [CmdletBinding()]
    param()

    return New-RecoveryProviderDescriptor `
        -ProviderId 'builtin.repository-filesystem' `
        -Name 'Built-in repository filesystem lifecycle' `
        -Version '1.0' `
        -Capabilities @(
            (New-RecoveryCapability `
                -Name PublishImageSet `
                -IsMutating $true `
                -Cancellation NotSupported `
                -Formats @('WIM', 'ESD', 'SplitWIM'))
            (New-RecoveryCapability `
                -Name TrashImageSet `
                -IsMutating $true `
                -Cancellation NotSupported)
            (New-RecoveryCapability `
                -Name RestoreImageSet `
                -IsMutating $true `
                -Cancellation NotSupported)
        ) `
        -Constraints @{
            PublicationModes = @('AtomicRename', 'CommitMarker')
            SupportsPermanentDeletion = $false
            PreservesFailedPublication = $true
        }
}

function New-RecoveryImageSetPublicationPlan {
    <#
    .SYNOPSIS
    Creates a non-executing plan to publish one verified staged Image Set.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$RepositoryPath,

        [Parameter(Mandatory)]
        [Guid]$StagingOperationId
    )

    $repository = Get-RecoveryLifecycleRepository -RepositoryPath $RepositoryPath
    $stagingPath = Join-Path `
        (Join-Path $repository.RepositoryPath '.staging') `
        $StagingOperationId.ToString()
    $manifest = Get-RecoveryLifecycleManifest -ImageSetPath $stagingPath
    $imageSetId = [Guid][string](Get-RecoveryLifecycleProperty `
        $manifest `
        'ImageSetId')
    $provenance = Get-RecoveryLifecycleProperty $manifest 'Provenance'
    $captureOperationId = [Guid][string](Get-RecoveryLifecycleProperty `
        $provenance `
        'OperationId')
    if ($captureOperationId -ne $StagingOperationId) {
        throw 'The staging directory does not match manifest provenance OperationId.'
    }

    $status = Get-RecoveryImageSetStatus `
        -ImageSetPath $stagingPath `
        -ExpectedImageSetId $imageSetId.ToString()
    if ($status.State -ne 'Available') {
        throw "Only a verified, structurally available Image Set can be published: $($status.Reason)"
    }

    $destinationPath = Join-Path `
        $repository.RepositoryPath `
        $imageSetId.ToString()
    $trashPath = Join-Path `
        (Join-Path $repository.RepositoryPath '.trash') `
        $imageSetId.ToString()
    if ((Test-Path -LiteralPath $destinationPath) -or
        (Test-Path -LiteralPath $trashPath)) {
        throw 'The permanent ImageSetId already exists in the repository or trash.'
    }

    $files = @(Get-RecoveryLifecycleFileSnapshot -RootPath $stagingPath)
    Assert-RecoveryLifecycleChecksums `
        -ImageSetPath $stagingPath `
        -Files $files

    $mutations = if ($repository.PublicationMode -eq 'AtomicRename') {
        @([pscustomobject][ordered]@{
                Sequence = 1
                Action = 'AtomicRenameStagedImageSet'
                Source = $stagingPath
                Target = $destinationPath
            })
    }
    else {
        @(
            [pscustomobject][ordered]@{
                Sequence = 1
                Action = 'CopyStagedImageSet'
                Source = $stagingPath
                Target = $destinationPath
            }
            [pscustomobject][ordered]@{
                Sequence = 2
                Action = 'WriteCommitMarker'
                Source = $null
                Target = Join-Path $destinationPath 'COMMITTED'
            }
        )
    }

    return New-RecoveryOperationPlan `
        -OperationType PublishImageSet `
        -IsMutating $true `
        -ProviderId 'builtin.repository-filesystem' `
        -Parameters @{
            RepositoryId = $repository.RepositoryId
            RepositoryPath = $repository.RepositoryPath
            PublicationMode = $repository.PublicationMode
            StagingOperationId = $StagingOperationId
            ImageSetId = $imageSetId
            SourcePath = $stagingPath
            DestinationPath = $destinationPath
            TrashPath = $trashPath
            FileSnapshot = $files
        } `
        -PlannedMutations $mutations
}

function New-RecoveryImageSetTrashPlan {
    <#
    .SYNOPSIS
    Creates a non-executing plan to move one published Image Set to trash.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$RepositoryPath,

        [Parameter(Mandatory)]
        [Guid]$ImageSetId
    )

    $repository = Get-RecoveryLifecycleRepository -RepositoryPath $RepositoryPath
    $sourcePath = Join-Path $repository.RepositoryPath $ImageSetId.ToString()
    if (-not (Test-Path -LiteralPath $sourcePath -PathType Container)) {
        throw "Published Image Set was not found: $sourcePath"
    }
    if ($repository.PublicationMode -eq 'CommitMarker' -and
        -not (Test-Path -LiteralPath (Join-Path $sourcePath 'COMMITTED') `
            -PathType Leaf)) {
        throw 'The Image Set is not published because COMMITTED is absent.'
    }

    $manifest = Get-RecoveryLifecycleManifest -ImageSetPath $sourcePath
    if ([Guid][string](Get-RecoveryLifecycleProperty $manifest 'ImageSetId') -ne
        $ImageSetId) {
        throw 'The Image Set manifest identity does not match the selected path.'
    }
    $status = Get-RecoveryImageSetStatus -ImageSetPath $sourcePath
    if ($status.State -notin @('Available', 'Unverified', 'Quarantined')) {
        throw "Image Set state requires manual inspection before trash: $($status.State)"
    }

    $trashRoot = Join-Path $repository.RepositoryPath '.trash'
    $destinationPath = Join-Path $trashRoot $ImageSetId.ToString()
    if (Test-Path -LiteralPath $destinationPath) {
        throw "Trash already contains this permanent ImageSetId: $destinationPath"
    }
    if (Test-Path -LiteralPath $trashRoot -PathType Container) {
        $trashRootItem = Get-Item `
            -LiteralPath $trashRoot `
            -Force `
            -ErrorAction Stop
        if (($trashRootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'Repository trash root must not be a reparse point.'
        }
    }

    $manifestPath = Join-Path $sourcePath 'manifest.json'
    $mutations = New-Object System.Collections.Generic.List[object]
    $sequence = 1
    if (-not (Test-Path -LiteralPath $trashRoot -PathType Container)) {
        $mutations.Add([pscustomobject][ordered]@{
                Sequence = $sequence
                Action = 'CreateTrashDirectory'
                Source = $null
                Target = $trashRoot
            })
        $sequence++
    }
    $mutations.Add([pscustomobject][ordered]@{
            Sequence = $sequence
            Action = 'MoveImageSetToTrash'
            Source = $sourcePath
            Target = $destinationPath
        })

    return New-RecoveryOperationPlan `
        -OperationType TrashImageSet `
        -IsMutating $true `
        -ProviderId 'builtin.repository-filesystem' `
        -Parameters @{
            RepositoryId = $repository.RepositoryId
            RepositoryPath = $repository.RepositoryPath
            PublicationMode = $repository.PublicationMode
            ImageSetId = $ImageSetId
            SourcePath = $sourcePath
            DestinationPath = $destinationPath
            TrashRoot = $trashRoot
            ManifestSha256 = Get-RecoveryLifecycleSha256 `
                -LiteralPath $manifestPath
        } `
        -PlannedMutations $mutations.ToArray()
}

function New-RecoveryImageSetRestorePlan {
    <#
    .SYNOPSIS
    Creates a non-executing plan to restore one Image Set from trash.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$RepositoryPath,

        [Parameter(Mandatory)]
        [Guid]$ImageSetId
    )

    if ($ImageSetId -eq [Guid]::Empty) {
        throw 'ImageSetId must be a non-empty UUID.'
    }
    $repository = Get-RecoveryLifecycleRepository -RepositoryPath $RepositoryPath
    $trashRoot = Join-Path $repository.RepositoryPath '.trash'
    $sourcePath = Join-Path $trashRoot $ImageSetId.ToString()
    $destinationPath = Join-Path `
        $repository.RepositoryPath `
        $ImageSetId.ToString()
    if (-not (Test-Path -LiteralPath $trashRoot -PathType Container)) {
        throw "Repository trash root was not found: $trashRoot"
    }
    $trashRootItem = Get-Item -LiteralPath $trashRoot -Force -ErrorAction Stop
    if (($trashRootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'Repository trash root must not be a reparse point.'
    }
    if (-not (Test-Path -LiteralPath $sourcePath -PathType Container)) {
        throw "Trashed Image Set was not found: $sourcePath"
    }
    if (Test-Path -LiteralPath $destinationPath) {
        throw "Published destination already contains this ImageSetId: $destinationPath"
    }

    $manifest = Get-RecoveryLifecycleManifest -ImageSetPath $sourcePath
    if ([Guid][string](Get-RecoveryLifecycleProperty $manifest 'ImageSetId') -ne
        $ImageSetId) {
        throw 'The trashed Image Set manifest identity does not match the selected path.'
    }
    if ($repository.PublicationMode -eq 'CommitMarker' -and
        -not (Test-Path -LiteralPath (Join-Path $sourcePath 'COMMITTED') `
            -PathType Leaf)) {
        throw 'The trashed Image Set lacks its required COMMITTED marker.'
    }
    $status = Get-RecoveryImageSetStatus `
        -ImageSetPath $sourcePath `
        -ExpectedImageSetId $ImageSetId.ToString()
    if ($status.State -notin @('Available', 'Quarantined')) {
        throw "Trashed Image Set is not safely restorable: $($status.State)"
    }
    $files = @(Get-RecoveryLifecycleFileSnapshot -RootPath $sourcePath)
    Assert-RecoveryLifecycleChecksums `
        -ImageSetPath $sourcePath `
        -Files $files

    return New-RecoveryOperationPlan `
        -OperationType RestoreImageSet `
        -IsMutating $true `
        -ProviderId 'builtin.repository-filesystem' `
        -Parameters @{
            RepositoryId = $repository.RepositoryId
            RepositoryPath = $repository.RepositoryPath
            PublicationMode = $repository.PublicationMode
            ImageSetId = $ImageSetId
            SourcePath = $sourcePath
            DestinationPath = $destinationPath
            TrashRoot = $trashRoot
            ManifestSha256 = Get-RecoveryLifecycleSha256 `
                -LiteralPath (Join-Path $sourcePath 'manifest.json')
            FileSnapshot = $files
        } `
        -PlannedMutations @([pscustomobject][ordered]@{
                Sequence = 1
                Action = 'RestoreImageSetFromTrash'
                Source = $sourcePath
                Target = $destinationPath
            })
}

function Assert-RecoveryLifecyclePlan {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$Plan,

        [Parameter(Mandatory)]
        [ValidateSet('PublishImageSet', 'TrashImageSet', 'RestoreImageSet')]
        [string]$OperationType
    )

    if ($Plan.SchemaId -ne 'winpe-recovery.operation-plan' -or
        $Plan.SchemaVersion -ne '1.0' -or
        $Plan.OperationType -ne $OperationType -or
        -not $Plan.IsMutating -or
        $Plan.ProviderId -ne 'builtin.repository-filesystem') {
        throw 'Repository lifecycle plan contract is invalid or unsupported.'
    }

    $parameters = $Plan.Parameters
    $repository = Get-RecoveryLifecycleRepository `
        -RepositoryPath $parameters.RepositoryPath
    if ([string]$repository.RepositoryId -ne [string]$parameters.RepositoryId -or
        [string]$repository.PublicationMode -ne
            [string]$parameters.PublicationMode) {
        throw 'Repository identity or publication mode changed after planning.'
    }

    if ($OperationType -eq 'PublishImageSet') {
        $expectedSource = Join-Path `
            (Join-Path $repository.RepositoryPath '.staging') `
            ([Guid]$parameters.StagingOperationId).ToString()
        $expectedDestination = Join-Path `
            $repository.RepositoryPath `
            ([Guid]$parameters.ImageSetId).ToString()
    }
    elseif ($OperationType -eq 'TrashImageSet') {
        $expectedSource = Join-Path `
            $repository.RepositoryPath `
            ([Guid]$parameters.ImageSetId).ToString()
        $expectedDestination = Join-Path `
            (Join-Path $repository.RepositoryPath '.trash') `
            ([Guid]$parameters.ImageSetId).ToString()
    }
    else {
        $expectedSource = Join-Path `
            (Join-Path $repository.RepositoryPath '.trash') `
            ([Guid]$parameters.ImageSetId).ToString()
        $expectedDestination = Join-Path `
            $repository.RepositoryPath `
            ([Guid]$parameters.ImageSetId).ToString()
    }
    if (-not ([IO.Path]::GetFullPath([string]$parameters.SourcePath)).Equals(
            [IO.Path]::GetFullPath($expectedSource),
            [StringComparison]::OrdinalIgnoreCase
        ) -or
        -not ([IO.Path]::GetFullPath([string]$parameters.DestinationPath)).Equals(
            [IO.Path]::GetFullPath($expectedDestination),
            [StringComparison]::OrdinalIgnoreCase
        )) {
        throw 'Repository lifecycle plan paths do not match their bound identities.'
    }
    if ($OperationType -in @('TrashImageSet', 'RestoreImageSet')) {
        $expectedTrashRoot = Join-Path $repository.RepositoryPath '.trash'
        if (-not ([IO.Path]::GetFullPath([string]$parameters.TrashRoot)).Equals(
                [IO.Path]::GetFullPath($expectedTrashRoot),
                [StringComparison]::OrdinalIgnoreCase
            )) {
            throw 'Trash root does not match the bound repository.'
        }
    }

    return $repository
}

function Copy-RecoveryLifecycleSnapshot {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$SourcePath,

        [Parameter(Mandatory)]
        [string]$DestinationPath,

        [Parameter(Mandatory)]
        [object[]]$Files
    )

    [void][IO.Directory]::CreateDirectory($DestinationPath)
    foreach ($file in $Files) {
        $source = Join-Path $SourcePath $file.RelativePath
        $destination = Join-Path $DestinationPath $file.RelativePath
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $destination))
        [IO.File]::Copy($source, $destination, $false)
    }
}

function Write-RecoveryLifecycleCommitMarker {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$LiteralPath,

        [Parameter(Mandatory)]
        [Guid]$PlanId
    )

    $stream = $null
    $writer = $null
    try {
        $stream = New-Object IO.FileStream(
            $LiteralPath,
            [IO.FileMode]::CreateNew,
            [IO.FileAccess]::Write,
            [IO.FileShare]::None
        )
        $writer = New-Object IO.StreamWriter(
            $stream,
            (New-Object Text.UTF8Encoding($false))
        )
        $writer.WriteLine($PlanId.ToString())
        $writer.Flush()
        $stream.Flush($true)
    }
    finally {
        if ($writer) { $writer.Dispose() }
        elseif ($stream) { $stream.Dispose() }
    }
}

function Invoke-RecoveryImageSetPublication {
    <#
    .SYNOPSIS
    Executes an explicitly confirmed Image Set publication plan.
    #>
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
    param (
        [Parameter(Mandatory)]
        [object]$Plan,

        [Guid]$ConfirmedPlanId
    )

    $repository = Assert-RecoveryLifecyclePlan `
        -Plan $Plan `
        -OperationType PublishImageSet
    $parameters = $Plan.Parameters
    $description = "Publish staged Image Set '$($parameters.ImageSetId)'"
    if (-not $PSCmdlet.ShouldProcess($parameters.DestinationPath, $description)) {
        return [pscustomobject]@{
            OperationId = $Plan.OperationId
            Status = 'WhatIf'
            DestinationPath = $parameters.DestinationPath
        }
    }
    if (-not $PSBoundParameters.ContainsKey('ConfirmedPlanId') -or
        $ConfirmedPlanId -ne [Guid]$Plan.OperationId) {
        throw 'ConfirmedPlanId must exactly match the displayed publication plan.'
    }

    $manifest = Get-RecoveryLifecycleManifest `
        -ImageSetPath $parameters.SourcePath
    if ([Guid][string](Get-RecoveryLifecycleProperty $manifest 'ImageSetId') -ne
        [Guid]$parameters.ImageSetId) {
        throw 'Staged ImageSetId changed after planning.'
    }
    $provenance = Get-RecoveryLifecycleProperty $manifest 'Provenance'
    if ([Guid][string](Get-RecoveryLifecycleProperty $provenance 'OperationId') -ne
        [Guid]$parameters.StagingOperationId) {
        throw 'Staged provenance OperationId changed after planning.'
    }
    $status = Get-RecoveryImageSetStatus `
        -ImageSetPath $parameters.SourcePath `
        -ExpectedImageSetId ([Guid]$parameters.ImageSetId).ToString()
    if ($status.State -ne 'Available') {
        throw "Staged Image Set is no longer publishable: $($status.Reason)"
    }
    Assert-RecoveryLifecycleSnapshot `
        -RootPath $parameters.SourcePath `
        -ExpectedFiles @($parameters.FileSnapshot)
    Assert-RecoveryLifecycleChecksums `
        -ImageSetPath $parameters.SourcePath `
        -Files @($parameters.FileSnapshot)
    if ((Test-Path -LiteralPath $parameters.DestinationPath) -or
        (Test-Path -LiteralPath $parameters.TrashPath)) {
        throw 'The permanent ImageSetId appeared after planning; publication stopped.'
    }

    $stagingPreserved = $false
    if ($repository.PublicationMode -eq 'AtomicRename') {
        [IO.Directory]::Move(
            [string]$parameters.SourcePath,
            [string]$parameters.DestinationPath
        )
    }
    else {
        Copy-RecoveryLifecycleSnapshot `
            -SourcePath $parameters.SourcePath `
            -DestinationPath $parameters.DestinationPath `
            -Files @($parameters.FileSnapshot)
        Assert-RecoveryLifecycleSnapshot `
            -RootPath $parameters.DestinationPath `
            -ExpectedFiles @($parameters.FileSnapshot)
        Write-RecoveryLifecycleCommitMarker `
            -LiteralPath (Join-Path $parameters.DestinationPath 'COMMITTED') `
            -PlanId $Plan.OperationId
        $stagingPreserved = $true
    }

    return New-RecoveryOperationResult `
        -OperationId $Plan.OperationId `
        -OperationType PublishImageSet `
        -Status Succeeded `
        -ProviderId 'builtin.repository-filesystem' `
        -Data ([pscustomobject][ordered]@{
            RepositoryId = $parameters.RepositoryId
            ImageSetId = $parameters.ImageSetId
            PublishedPath = $parameters.DestinationPath
            PublicationMode = $parameters.PublicationMode
            StagingPreserved = $stagingPreserved
        })
}

function Invoke-RecoveryImageSetTrash {
    <#
    .SYNOPSIS
    Executes an explicitly confirmed recoverable move to repository trash.
    #>
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
    param (
        [Parameter(Mandatory)]
        [object]$Plan,

        [Guid]$ConfirmedPlanId
    )

    [void](Assert-RecoveryLifecyclePlan `
        -Plan $Plan `
        -OperationType TrashImageSet)
    $parameters = $Plan.Parameters
    $description = "Move Image Set '$($parameters.ImageSetId)' to repository trash"
    if (-not $PSCmdlet.ShouldProcess($parameters.SourcePath, $description)) {
        return [pscustomobject]@{
            OperationId = $Plan.OperationId
            Status = 'WhatIf'
            DestinationPath = $parameters.DestinationPath
        }
    }
    if (-not $PSBoundParameters.ContainsKey('ConfirmedPlanId') -or
        $ConfirmedPlanId -ne [Guid]$Plan.OperationId) {
        throw 'ConfirmedPlanId must exactly match the displayed trash plan.'
    }

    $manifest = Get-RecoveryLifecycleManifest `
        -ImageSetPath $parameters.SourcePath
    if ([Guid][string](Get-RecoveryLifecycleProperty $manifest 'ImageSetId') -ne
        [Guid]$parameters.ImageSetId -or
        (Get-RecoveryLifecycleSha256 `
            -LiteralPath (Join-Path $parameters.SourcePath 'manifest.json')) -ne
            $parameters.ManifestSha256) {
        throw 'Image Set identity changed after the trash plan was created.'
    }
    $status = Get-RecoveryImageSetStatus -ImageSetPath $parameters.SourcePath
    if ($status.State -notin @('Available', 'Unverified', 'Quarantined')) {
        throw "Image Set state changed and requires inspection: $($status.State)"
    }
    if (Test-Path -LiteralPath $parameters.DestinationPath) {
        throw 'Trash destination appeared after planning; move stopped.'
    }
    if (-not (Test-Path -LiteralPath $parameters.TrashRoot -PathType Container)) {
        [void][IO.Directory]::CreateDirectory($parameters.TrashRoot)
    }
    $trashRoot = Get-Item `
        -LiteralPath $parameters.TrashRoot `
        -Force `
        -ErrorAction Stop
    if (($trashRoot.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'Repository trash root became a reparse point.'
    }

    [IO.Directory]::Move(
        [string]$parameters.SourcePath,
        [string]$parameters.DestinationPath
    )

    return New-RecoveryOperationResult `
        -OperationId $Plan.OperationId `
        -OperationType TrashImageSet `
        -Status Succeeded `
        -ProviderId 'builtin.repository-filesystem' `
        -Data ([pscustomobject][ordered]@{
            RepositoryId = $parameters.RepositoryId
            ImageSetId = $parameters.ImageSetId
            TrashPath = $parameters.DestinationPath
            Recoverable = $true
        })
}

function Invoke-RecoveryImageSetRestore {
    <#
    .SYNOPSIS
    Executes an explicitly confirmed restoration from repository trash.
    #>
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
    param (
        [Parameter(Mandatory)]
        [object]$Plan,

        [Guid]$ConfirmedPlanId
    )

    $repository = Assert-RecoveryLifecyclePlan `
        -Plan $Plan `
        -OperationType RestoreImageSet
    $parameters = $Plan.Parameters
    $description = "Restore Image Set '$($parameters.ImageSetId)' from repository trash"
    if (-not $PSCmdlet.ShouldProcess($parameters.DestinationPath, $description)) {
        return [pscustomobject]@{
            OperationId = $Plan.OperationId
            Status = 'WhatIf'
            DestinationPath = $parameters.DestinationPath
        }
    }
    if (-not $PSBoundParameters.ContainsKey('ConfirmedPlanId') -or
        $ConfirmedPlanId -ne [Guid]$Plan.OperationId) {
        throw 'ConfirmedPlanId must exactly match the displayed restoration plan.'
    }

    if (Test-Path -LiteralPath $parameters.DestinationPath) {
        throw 'Published destination appeared after planning; restoration stopped.'
    }
    $manifest = Get-RecoveryLifecycleManifest `
        -ImageSetPath $parameters.SourcePath
    if ([Guid][string](Get-RecoveryLifecycleProperty $manifest 'ImageSetId') -ne
        [Guid]$parameters.ImageSetId -or
        (Get-RecoveryLifecycleSha256 `
            -LiteralPath (Join-Path $parameters.SourcePath 'manifest.json')) -ne
            $parameters.ManifestSha256) {
        throw 'Trashed Image Set identity changed after the restoration plan was created.'
    }
    if ($repository.PublicationMode -eq 'CommitMarker' -and
        -not (Test-Path -LiteralPath (Join-Path $parameters.SourcePath 'COMMITTED') `
            -PathType Leaf)) {
        throw 'The required COMMITTED marker changed after planning.'
    }
    $status = Get-RecoveryImageSetStatus `
        -ImageSetPath $parameters.SourcePath `
        -ExpectedImageSetId ([Guid]$parameters.ImageSetId).ToString()
    if ($status.State -notin @('Available', 'Quarantined')) {
        throw "Trashed Image Set state changed and is not safely restorable: $($status.State)"
    }
    Assert-RecoveryLifecycleSnapshot `
        -RootPath $parameters.SourcePath `
        -ExpectedFiles @($parameters.FileSnapshot)
    Assert-RecoveryLifecycleChecksums `
        -ImageSetPath $parameters.SourcePath `
        -Files @($parameters.FileSnapshot)

    [IO.Directory]::Move(
        [string]$parameters.SourcePath,
        [string]$parameters.DestinationPath
    )

    return New-RecoveryOperationResult `
        -OperationId $Plan.OperationId `
        -OperationType RestoreImageSet `
        -Status Succeeded `
        -ProviderId 'builtin.repository-filesystem' `
        -Data ([pscustomobject][ordered]@{
            RepositoryId = $parameters.RepositoryId
            ImageSetId = $parameters.ImageSetId
            RestoredPath = $parameters.DestinationPath
            PublicationMode = $parameters.PublicationMode
            Quarantined = $status.State -eq 'Quarantined'
        })
}

Export-ModuleMember -Function @(
    'Get-RecoveryRepositoryLifecycleProvider'
    'Invoke-RecoveryImageSetPublication'
    'Invoke-RecoveryImageSetRestore'
    'Invoke-RecoveryImageSetTrash'
    'New-RecoveryImageSetPublicationPlan'
    'New-RecoveryImageSetRestorePlan'
    'New-RecoveryImageSetTrashPlan'
)
