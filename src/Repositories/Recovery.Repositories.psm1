#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) `
        'Core/Time/Recovery.Time.psd1') -ErrorAction Stop

function Get-RecoveryRepositoryProperty {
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

function Resolve-RecoveryRepositoryPath {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$SearchRoot
    )

    $expanded = [Environment]::ExpandEnvironmentVariables($SearchRoot)
    if (-not [System.IO.Path]::IsPathRooted($expanded)) {
        $expanded = Join-Path (Get-Location).ProviderPath $expanded
    }
    $resolved = [System.IO.Path]::GetFullPath($expanded)

    if ((Split-Path -Leaf $resolved) -ieq 'RecoveryImages') {
        return $resolved
    }

    return Join-Path $resolved 'RecoveryImages'
}

function Read-RecoveryRepositoryJson {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$LiteralPath
    )

    try {
        return Get-Content -LiteralPath $LiteralPath -Raw -ErrorAction Stop |
            ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        throw "JSON document is unreadable: $LiteralPath. $($_.Exception.Message)"
    }
}

function Test-RecoveryRepositoryGuid {
    [CmdletBinding()]
    param (
        [AllowNull()]
        [object]$Value
    )

    $parsed = [Guid]::Empty
    return [Guid]::TryParse([string]$Value, [ref]$parsed)
}

function Test-RecoveryRepositoryRelativePath {
    [CmdletBinding()]
    param (
        [AllowNull()]
        [object]$Value
    )

    $path = [string]$Value
    if ([string]::IsNullOrWhiteSpace($path) -or
        [System.IO.Path]::IsPathRooted($path)) {
        return $false
    }

    $segments = @($path -split '[\\/]')
    if ($segments -contains '..' -or $segments -contains '.' -or
        $segments -contains '') {
        return $false
    }

    return $true
}

function Get-RecoveryRepositoryContractState {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$Document
    )

    if ((Get-RecoveryRepositoryProperty $Document 'SchemaId') -ne
        'winpe-recovery.repository' -or
        (Get-RecoveryRepositoryProperty $Document 'SchemaVersion') -ne '1.0') {
        return [pscustomobject]@{
            State = 'UnsupportedFormat'
            Reason = 'The repository schema identity or version is unsupported.'
        }
    }

    if (-not (Test-RecoveryRepositoryGuid `
                (Get-RecoveryRepositoryProperty $Document 'RepositoryId'))) {
        return [pscustomobject]@{
            State = 'Corrupt'
            Reason = 'RepositoryId is missing or is not a UUID.'
        }
    }

    $publicationMode = [string](Get-RecoveryRepositoryProperty `
            $Document `
            'PublicationMode')
    if ($publicationMode -notin @('AtomicRename', 'CommitMarker')) {
        return [pscustomobject]@{
            State = 'Corrupt'
            Reason = 'PublicationMode must be AtomicRename or CommitMarker.'
        }
    }

    $createdAt = [DateTimeOffset]::MinValue
    if (-not [DateTimeOffset]::TryParse(
            [string](Get-RecoveryRepositoryProperty $Document 'CreatedAtUtc'),
            [ref]$createdAt)) {
        return [pscustomobject]@{
            State = 'Corrupt'
            Reason = 'CreatedAtUtc is missing or invalid.'
        }
    }

    return [pscustomobject]@{ State = 'Available'; Reason = $null }
}

function Find-RecoveryImageRepository {
    <#
    .SYNOPSIS
    Finds repository markers at known locations beneath explicit roots.

    .DESCRIPTION
    Checks only <root>/RecoveryImages/repository.json (or repository.json when
    SearchRoot itself is RecoveryImages). It never recursively crawls a volume.
    Invalid markers are returned with a diagnostic state instead of selected.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string[]]$SearchRoot
    )

    $seen = New-Object 'System.Collections.Generic.HashSet[string]' `
        ([StringComparer]::OrdinalIgnoreCase)

    foreach ($root in $SearchRoot) {
        $repositoryPath = Resolve-RecoveryRepositoryPath -SearchRoot $root
        if (-not $seen.Add($repositoryPath)) {
            continue
        }

        $markerPath = Join-Path $repositoryPath 'repository.json'
        if (-not (Test-Path -LiteralPath $markerPath -PathType Leaf)) {
            continue
        }

        $document = $null
        $state = 'Corrupt'
        $reason = $null
        try {
            $document = Read-RecoveryRepositoryJson -LiteralPath $markerPath
            $contract = Get-RecoveryRepositoryContractState -Document $document
            $state = $contract.State
            $reason = $contract.Reason
        }
        catch {
            $reason = $_.Exception.Message
        }

        [pscustomobject][ordered]@{
            RepositoryPath = $repositoryPath
            MarkerPath = $markerPath
            State = $state
            RepositoryId = if ($document) {
                Get-RecoveryRepositoryProperty $document 'RepositoryId'
            }
            else { $null }
            FriendlyName = if ($document) {
                Get-RecoveryRepositoryProperty $document 'FriendlyName'
            }
            else { $null }
            PublicationMode = if ($document) {
                Get-RecoveryRepositoryProperty $document 'PublicationMode'
            }
            else { $null }
            Reason = $reason
        }
    }
}

function Get-RecoveryImageSetAssessment {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [System.IO.DirectoryInfo]$Directory,

        [string]$ExpectedImageSetId
    )

    $imageSetId = if ([string]::IsNullOrWhiteSpace($ExpectedImageSetId)) {
        $Directory.Name
    }
    else {
        $ExpectedImageSetId
    }
    $result = [ordered]@{
        ImageSetId = $imageSetId
        Path = $Directory.FullName
        State = 'Incomplete'
        FriendlyName = $null
        Version = $null
        CaptureType = $null
        ImageFormat = $null
        VerificationStatus = $null
        CapturedAtUtc = $null
        VerifiedAtUtc = $null
        Reason = $null
    }

    if (-not (Test-RecoveryRepositoryGuid $imageSetId)) {
        $result.State = 'Corrupt'
        $result.Reason = 'The Image Set directory name is not a UUID.'
        return [pscustomobject]$result
    }

    if (Test-Path -LiteralPath (Join-Path $Directory.FullName 'QUARANTINED') `
            -PathType Leaf) {
        $result.State = 'Quarantined'
        $result.Reason = 'The Image Set has an explicit QUARANTINED marker.'
        return [pscustomobject]$result
    }

    $documentNames = @('manifest.json', 'metadata.json', 'checksums.json',
        'layout.json')
    foreach ($name in $documentNames) {
        if (-not (Test-Path -LiteralPath (Join-Path $Directory.FullName $name) `
                -PathType Leaf)) {
            $result.Reason = "Required document is missing: $name"
            return [pscustomobject]$result
        }
    }

    try {
        $manifest = Read-RecoveryRepositoryJson `
            -LiteralPath (Join-Path $Directory.FullName 'manifest.json')
        $metadata = Read-RecoveryRepositoryJson `
            -LiteralPath (Join-Path $Directory.FullName 'metadata.json')
        $checksums = Read-RecoveryRepositoryJson `
            -LiteralPath (Join-Path $Directory.FullName 'checksums.json')
        $layout = Read-RecoveryRepositoryJson `
            -LiteralPath (Join-Path $Directory.FullName 'layout.json')
    }
    catch {
        $result.State = 'Corrupt'
        $result.Reason = $_.Exception.Message
        return [pscustomobject]$result
    }

    $contracts = @(
        @{ Document = $manifest; Id = 'winpe-recovery.image-set-manifest' }
        @{ Document = $metadata; Id = 'winpe-recovery.image-set-metadata' }
        @{ Document = $checksums; Id = 'winpe-recovery.image-set-checksums' }
        @{ Document = $layout; Id = 'winpe-recovery.image-set-layout' }
    )
    foreach ($contract in $contracts) {
        if ((Get-RecoveryRepositoryProperty $contract.Document 'SchemaId') -ne
            $contract.Id -or
            (Get-RecoveryRepositoryProperty $contract.Document 'SchemaVersion') -ne
            '1.0') {
            $result.State = 'UnsupportedFormat'
            $result.Reason = "Unsupported document contract: $($contract.Id)"
            return [pscustomobject]$result
        }

        if ([string](Get-RecoveryRepositoryProperty `
                    $contract.Document `
                    'ImageSetId') -ne $imageSetId) {
            $result.State = 'Corrupt'
            $result.Reason = 'A document ImageSetId does not match its directory.'
            return [pscustomobject]$result
        }
    }

    $result.FriendlyName = Get-RecoveryRepositoryProperty $metadata 'FriendlyName'
    $result.Version = Get-RecoveryRepositoryProperty $metadata 'Version'
    $result.CaptureType = Get-RecoveryRepositoryProperty $manifest 'CaptureType'
    $result.CapturedAtUtc = Get-RecoveryRepositoryProperty $manifest 'CreatedAtUtc'
    $result.VerifiedAtUtc = Get-RecoveryRepositoryProperty $manifest 'VerifiedAtUtc'
    $result.VerificationStatus = Get-RecoveryRepositoryProperty `
        $manifest `
        'VerificationStatus'

    if ([string]::IsNullOrWhiteSpace([string]$result.FriendlyName)) {
        $result.State = 'Corrupt'
        $result.Reason = 'FriendlyName is missing from metadata.json.'
        return [pscustomobject]$result
    }

    if ((Get-RecoveryRepositoryProperty $checksums 'Algorithm') -ne 'SHA-256') {
        $result.State = 'UnsupportedFormat'
        $result.Reason = 'The checksum algorithm is unsupported.'
        return [pscustomobject]$result
    }

    if ((Get-RecoveryRepositoryProperty $layout 'LayoutKind') -notin @(
            'NotApplicable', 'WindowsVolume', 'SemanticDisk'
        )) {
        $result.State = 'Corrupt'
        $result.Reason = 'LayoutKind is missing or invalid.'
        return [pscustomobject]$result
    }

    if ($result.CaptureType -notin @('GeneralizedDeployment',
            'RecoverySnapshot', 'WindowsVolumeCapture')) {
        $result.State = 'Corrupt'
        $result.Reason = 'CaptureType is missing or invalid.'
        return [pscustomobject]$result
    }

    if ($result.VerificationStatus -notin @('NotRun', 'Passed', 'Failed')) {
        $result.State = 'Corrupt'
        $result.Reason = 'VerificationStatus is missing or invalid.'
        return [pscustomobject]$result
    }

    if ($result.CaptureType -eq 'GeneralizedDeployment') {
        $declaration = Get-RecoveryRepositoryProperty `
            $manifest `
            'GeneralizationDeclaration'
        if ($null -eq $declaration -or
            (Get-RecoveryRepositoryProperty `
                $declaration `
                'DeclaredByTechnician') -ne $true) {
            $result.State = 'Corrupt'
            $result.Reason = 'GeneralizedDeployment requires an explicit technician declaration.'
            return [pscustomobject]$result
        }
    }

    $provenance = Get-RecoveryRepositoryProperty $manifest 'Provenance'
    if ($null -eq $provenance -or
        -not (Test-RecoveryRepositoryGuid `
            (Get-RecoveryRepositoryProperty $provenance 'OperationId')) -or
        [string]::IsNullOrWhiteSpace([string](Get-RecoveryRepositoryProperty `
                $provenance `
                'PlatformVersion'))) {
        $result.State = 'Corrupt'
        $result.Reason = 'Required capture provenance is missing or invalid.'
        return [pscustomobject]$result
    }

    $images = @(Get-RecoveryRepositoryProperty $manifest 'Images')
    if ($images.Count -eq 0) {
        $result.State = 'Incomplete'
        $result.Reason = 'The manifest declares no image files.'
        return [pscustomobject]$result
    }

    $checksumFiles = @(Get-RecoveryRepositoryProperty $checksums 'Files')
    foreach ($checksumFile in $checksumFiles) {
        $checksumPath = Get-RecoveryRepositoryProperty $checksumFile 'Path'
        $checksumHash = [string](Get-RecoveryRepositoryProperty `
                $checksumFile `
                'Sha256')
        if (-not (Test-RecoveryRepositoryRelativePath $checksumPath) -or
            $checksumHash -notmatch '^[a-fA-F0-9]{64}$') {
            $result.State = 'Corrupt'
            $result.Reason = 'checksums.json contains an invalid path or SHA-256 value.'
            return [pscustomobject]$result
        }
    }

    foreach ($image in $images) {
        $relativePath = [string](Get-RecoveryRepositoryProperty $image 'Path')
        $format = [string](Get-RecoveryRepositoryProperty $image 'Format')
        $imageIndex = [UInt32]0
        if (-not [UInt32]::TryParse([string](Get-RecoveryRepositoryProperty `
                    $image `
                    'ImageIndex'), [ref]$imageIndex) -or $imageIndex -lt 1) {
            $result.State = 'Corrupt'
            $result.Reason = 'An image index is missing or invalid.'
            return [pscustomobject]$result
        }
        if (-not (Test-RecoveryRepositoryRelativePath $relativePath) -or
            -not ($relativePath -replace '\\', '/').StartsWith(
                'images/',
                [StringComparison]::OrdinalIgnoreCase)) {
            $result.State = 'Corrupt'
            $result.Reason = 'An image path is absolute, traverses, or leaves images/.'
            return [pscustomobject]$result
        }
        if ($format -notin @('WIM', 'ESD', 'SplitWIM')) {
            $result.State = 'UnsupportedFormat'
            $result.Reason = "Unsupported image format: $format"
            return [pscustomobject]$result
        }

        $extension = [System.IO.Path]::GetExtension($relativePath)
        $expectedExtension = @{
            WIM = '.wim'
            ESD = '.esd'
            SplitWIM = '.swm'
        }[$format]
        if ($extension -ine $expectedExtension) {
            $result.State = 'Corrupt'
            $result.Reason = 'An image format does not match its file extension.'
            return [pscustomobject]$result
        }

        $result.ImageFormat = $format
        $imagePath = Join-Path $Directory.FullName $relativePath
        if (-not (Test-Path -LiteralPath $imagePath -PathType Leaf)) {
            $result.State = 'Incomplete'
            $result.Reason = "Declared image is missing: $relativePath"
            return [pscustomobject]$result
        }

        $imageFile = Get-Item -LiteralPath $imagePath -ErrorAction Stop
        if (($imageFile.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            $result.State = 'Corrupt'
            $result.Reason = "Declared image is a reparse point: $relativePath"
            return [pscustomobject]$result
        }

        $checksum = @($checksumFiles | Where-Object {
                [string](Get-RecoveryRepositoryProperty $_ 'Path') -eq
                $relativePath
            } | Select-Object -First 1)
        if ($checksum.Count -eq 0 -or
            [string](Get-RecoveryRepositoryProperty $checksum[0] 'Sha256') `
                -notmatch '^[a-fA-F0-9]{64}$') {
            $result.State = 'Unverified'
            $result.Reason = "No valid recorded checksum exists for: $relativePath"
            return [pscustomobject]$result
        }


        $manifestSize = [UInt64]0
        $checksumSize = [UInt64]0
        if (-not [UInt64]::TryParse([string](Get-RecoveryRepositoryProperty `
                    $image `
                    'SizeBytes'), [ref]$manifestSize) -or
            -not [UInt64]::TryParse([string](Get-RecoveryRepositoryProperty `
                    $checksum[0] `
                    'SizeBytes'), [ref]$checksumSize) -or
            $manifestSize -ne [UInt64]$imageFile.Length -or
            $checksumSize -ne [UInt64]$imageFile.Length) {
            $result.State = 'Unverified'
            $result.Reason = "Recorded size does not match: $relativePath"
            return [pscustomobject]$result
        }
    }

    if ($result.VerificationStatus -eq 'Failed') {
        $result.State = 'Corrupt'
        $result.Reason = 'Offline image verification failed.'
        return [pscustomobject]$result
    }
    if ($result.VerificationStatus -ne 'Passed') {
        $result.State = 'Unverified'
        $result.Reason = 'Offline image verification has not passed.'
        return [pscustomobject]$result
    }

    $result.State = 'Available'
    return [pscustomobject]$result
}

function Get-RecoveryImageSetStatus {
    <#
    .SYNOPSIS
    Assesses one explicitly supplied Image Set directory without changing it.

    .PARAMETER ExpectedImageSetId
    Allows a staging directory named for an operation to be checked against its
    intended final ImageSetId. Normal catalog discovery never uses this option.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$ImageSetPath,

        [string]$ExpectedImageSetId
    )

    $resolvedPath = [System.IO.Path]::GetFullPath($ImageSetPath)
    if (-not (Test-Path -LiteralPath $resolvedPath -PathType Container)) {
        throw "Image Set directory was not found: $resolvedPath"
    }
    $directory = Get-Item -LiteralPath $resolvedPath -ErrorAction Stop
    if (($directory.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Image Set directory must not be a reparse point: $resolvedPath"
    }

    return Get-RecoveryImageSetAssessment `
        -Directory $directory `
        -ExpectedImageSetId $ExpectedImageSetId
}

function Get-RecoveryImageCatalog {
    <#
    .SYNOPSIS
    Builds a disposable, read-only catalog from one explicit repository.

    .DESCRIPTION
    Enumerates only immediate UUID-named Image Set directories. It skips
    .staging and .trash, does not hash images, and never publishes, resumes,
    quarantines, or deletes repository content.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$RepositoryPath
    )

    $repositories = @(Find-RecoveryImageRepository -SearchRoot $RepositoryPath)
    if ($repositories.Count -ne 1) {
        throw "No repository marker was found at the explicit path: $RepositoryPath"
    }
    $repository = $repositories[0]
    if ($repository.State -ne 'Available') {
        throw "Repository marker is not usable: $($repository.Reason)"
    }

    $entries = New-Object System.Collections.Generic.List[object]
    $directories = @(Get-ChildItem `
            -LiteralPath $repository.RepositoryPath `
            -Directory `
            -ErrorAction Stop | Sort-Object Name)
    foreach ($directory in $directories) {
        if ($directory.Name -in @('.staging', '.trash')) {
            continue
        }
        if (($directory.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            continue
        }
        if ($repository.PublicationMode -eq 'CommitMarker' -and
            -not (Test-Path `
                -LiteralPath (Join-Path $directory.FullName 'COMMITTED') `
                -PathType Leaf)) {
            continue
        }

        try {
            $entries.Add((Get-RecoveryImageSetAssessment -Directory $directory))
        }
        catch {
            $entries.Add([pscustomobject][ordered]@{
                    ImageSetId = $directory.Name
                    Path = $directory.FullName
                    State = 'Corrupt'
                    FriendlyName = $null
                    Version = $null
                    CaptureType = $null
                    ImageFormat = $null
                    VerificationStatus = $null
                    Reason = "Image Set could not be inspected: $($_.Exception.Message)"
                })
        }
    }

    return [pscustomobject][ordered]@{
        SchemaId = 'winpe-recovery.image-catalog'
        SchemaVersion = '1.0'
        RepositoryId = $repository.RepositoryId
        RepositoryPath = $repository.RepositoryPath
        GeneratedAtUtc = Get-RecoveryUtcNow
        IsDisposable = $true
        Entries = $entries.ToArray()
    }
}

function Get-RecoveryImageSetLayout {
    <#
    .SYNOPSIS
    Reads the validated semantic layout for one explicit available Image Set.

    .DESCRIPTION
    Resolves only through the bounded disposable catalog. The function never
    searches outside the selected repository and performs no mutation.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$RepositoryPath,
        [Parameter(Mandatory)][Guid]$ImageSetId
    )

    if ($ImageSetId -eq [Guid]::Empty) {
        throw 'Image Set identity must be a non-empty UUID.'
    }
    $catalog = Get-RecoveryImageCatalog -RepositoryPath $RepositoryPath
    $selected = @($catalog.Entries | Where-Object {
            [string]$_.ImageSetId -ieq $ImageSetId.ToString()
        })
    if ($selected.Count -ne 1 -or
            [string]$selected[0].State -ne 'Available') {
        throw 'The explicitly selected Image Set is absent or unavailable.'
    }

    $layout = Read-RecoveryRepositoryJson `
        -LiteralPath (Join-Path $selected[0].Path 'layout.json')
    if ((Get-RecoveryRepositoryProperty $layout 'SchemaId') -ne
            'winpe-recovery.image-set-layout' -or
            (Get-RecoveryRepositoryProperty $layout 'SchemaVersion') -ne
            '1.0' -or
            -not ([string](Get-RecoveryRepositoryProperty `
                    $layout 'ImageSetId')).Equals(
                $ImageSetId.ToString(),
                [StringComparison]::OrdinalIgnoreCase)) {
        throw 'The selected Image Set layout contract changed or is invalid.'
    }
    return $layout
}

Export-ModuleMember -Function @(
    'Find-RecoveryImageRepository'
    'Get-RecoveryImageCatalog'
    'Get-RecoveryImageSetLayout'
    'Get-RecoveryImageSetStatus'
)
