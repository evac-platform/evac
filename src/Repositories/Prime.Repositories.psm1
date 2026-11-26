#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) `
        'Core/Time/Prime.Time.psd1') -ErrorAction Stop

function Get-PrimeRepositoryProperty {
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

function Resolve-PrimeRepositoryPath {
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

    # Existing repositories created before the EVAC rename use RecoveryImages;
    # they are discovered in place and never moved or renamed.
    $leaf = Split-Path -Leaf $resolved
    if ($leaf -ieq 'EvacImages' -or $leaf -ieq 'RecoveryImages') {
        return $resolved
    }

    $current = Join-Path $resolved 'EvacImages'
    $legacy = Join-Path $resolved 'RecoveryImages'
    if (-not (Test-Path -LiteralPath $current -PathType Container) -and
        (Test-Path -LiteralPath $legacy -PathType Container)) {
        return $legacy
    }

    return $current
}

function Read-PrimeRepositoryJson {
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

function Test-PrimeRepositoryGuid {
    [CmdletBinding()]
    param (
        [AllowNull()]
        [object]$Value
    )

    $parsed = [Guid]::Empty
    return [Guid]::TryParse([string]$Value, [ref]$parsed)
}

function Test-PrimeRepositoryRelativePath {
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

function Get-PrimeRepositoryContractState {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$Document
    )

    if ((Get-PrimeRepositoryProperty $Document 'SchemaId') -notin
        @('evac.repository','winpe-recovery.repository') -or
        (Get-PrimeRepositoryProperty $Document 'SchemaVersion') -ne '1.0') {
        return [pscustomobject]@{
            State = 'UnsupportedFormat'
            Reason = 'The repository schema identity or version is unsupported.'
        }
    }

    if (-not (Test-PrimeRepositoryGuid `
                (Get-PrimeRepositoryProperty $Document 'RepositoryId'))) {
        return [pscustomobject]@{
            State = 'Corrupt'
            Reason = 'RepositoryId is missing or is not a UUID.'
        }
    }

    $publicationMode = [string](Get-PrimeRepositoryProperty `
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
            [string](Get-PrimeRepositoryProperty $Document 'CreatedAtUtc'),
            [ref]$createdAt)) {
        return [pscustomobject]@{
            State = 'Corrupt'
            Reason = 'CreatedAtUtc is missing or invalid.'
        }
    }

    return [pscustomobject]@{ State = 'Available'; Reason = $null }
}

function Find-PrimeImageRepository {
    <#
    .SYNOPSIS
    Finds repository markers at known locations beneath explicit roots.

    .DESCRIPTION
    Checks only <root>/EvacImages/repository.json (or repository.json when
    SearchRoot itself is EvacImages; the legacy RecoveryImages name is also
    discovered in place). It never recursively crawls a volume.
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
        $repositoryPath = Resolve-PrimeRepositoryPath -SearchRoot $root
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
            $document = Read-PrimeRepositoryJson -LiteralPath $markerPath
            $contract = Get-PrimeRepositoryContractState -Document $document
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
                Get-PrimeRepositoryProperty $document 'RepositoryId'
            }
            else { $null }
            FriendlyName = if ($document) {
                Get-PrimeRepositoryProperty $document 'FriendlyName'
            }
            else { $null }
            PublicationMode = if ($document) {
                Get-PrimeRepositoryProperty $document 'PublicationMode'
            }
            else { $null }
            Reason = $reason
        }
    }
}

function Get-PrimeImageSetAssessment {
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

    if (-not (Test-PrimeRepositoryGuid $imageSetId)) {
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
        $manifest = Read-PrimeRepositoryJson `
            -LiteralPath (Join-Path $Directory.FullName 'manifest.json')
        $metadata = Read-PrimeRepositoryJson `
            -LiteralPath (Join-Path $Directory.FullName 'metadata.json')
        $checksums = Read-PrimeRepositoryJson `
            -LiteralPath (Join-Path $Directory.FullName 'checksums.json')
        $layout = Read-PrimeRepositoryJson `
            -LiteralPath (Join-Path $Directory.FullName 'layout.json')
    }
    catch {
        $result.State = 'Corrupt'
        $result.Reason = $_.Exception.Message
        return [pscustomobject]$result
    }

    $contracts = @(
        @{ Document = $manifest; Id = 'evac.image-set-manifest' }
        @{ Document = $metadata; Id = 'evac.image-set-metadata' }
        @{ Document = $checksums; Id = 'evac.image-set-checksums' }
        @{ Document = $layout; Id = 'evac.image-set-layout' }
    )
    foreach ($contract in $contracts) {
        if ((Get-PrimeRepositoryProperty $contract.Document 'SchemaId') -notin
            @($contract.Id, ($contract.Id -replace '^evac\.', 'winpe-recovery.')) -or
            (Get-PrimeRepositoryProperty $contract.Document 'SchemaVersion') -ne
            '1.0') {
            $result.State = 'UnsupportedFormat'
            $result.Reason = "Unsupported document contract: $($contract.Id)"
            return [pscustomobject]$result
        }

        if ([string](Get-PrimeRepositoryProperty `
                    $contract.Document `
                    'ImageSetId') -ne $imageSetId) {
            $result.State = 'Corrupt'
            $result.Reason = 'A document ImageSetId does not match its directory.'
            return [pscustomobject]$result
        }
    }

    $result.FriendlyName = Get-PrimeRepositoryProperty $metadata 'FriendlyName'
    $result.Version = Get-PrimeRepositoryProperty $metadata 'Version'
    $result.CaptureType = Get-PrimeRepositoryProperty $manifest 'CaptureType'
    $result.CapturedAtUtc = Get-PrimeRepositoryProperty $manifest 'CreatedAtUtc'
    $result.VerifiedAtUtc = Get-PrimeRepositoryProperty $manifest 'VerifiedAtUtc'
    $result.VerificationStatus = Get-PrimeRepositoryProperty `
        $manifest `
        'VerificationStatus'

    if ([string]::IsNullOrWhiteSpace([string]$result.FriendlyName)) {
        $result.State = 'Corrupt'
        $result.Reason = 'FriendlyName is missing from metadata.json.'
        return [pscustomobject]$result
    }

    if ((Get-PrimeRepositoryProperty $checksums 'Algorithm') -ne 'SHA-256') {
        $result.State = 'UnsupportedFormat'
        $result.Reason = 'The checksum algorithm is unsupported.'
        return [pscustomobject]$result
    }

    if ((Get-PrimeRepositoryProperty $layout 'LayoutKind') -notin @(
            'NotApplicable', 'WindowsVolume', 'SemanticDisk'
        )) {
        $result.State = 'Corrupt'
        $result.Reason = 'LayoutKind is missing or invalid.'
        return [pscustomobject]$result
    }

    if ($result.CaptureType -notin @('GeneralizedDeployment',
            'PrimeSnapshot', 'WindowsVolumeCapture')) {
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
        $declaration = Get-PrimeRepositoryProperty `
            $manifest `
            'GeneralizationDeclaration'
        if ($null -eq $declaration -or
            (Get-PrimeRepositoryProperty `
                $declaration `
                'DeclaredByTechnician') -ne $true) {
            $result.State = 'Corrupt'
            $result.Reason = 'GeneralizedDeployment requires an explicit technician declaration.'
            return [pscustomobject]$result
        }
    }

    $provenance = Get-PrimeRepositoryProperty $manifest 'Provenance'
    if ($null -eq $provenance -or
        -not (Test-PrimeRepositoryGuid `
            (Get-PrimeRepositoryProperty $provenance 'OperationId')) -or
        [string]::IsNullOrWhiteSpace([string](Get-PrimeRepositoryProperty `
                $provenance `
                'PlatformVersion'))) {
        $result.State = 'Corrupt'
        $result.Reason = 'Required capture provenance is missing or invalid.'
        return [pscustomobject]$result
    }

    $images = @(Get-PrimeRepositoryProperty $manifest 'Images')
    if ($images.Count -eq 0) {
        $result.State = 'Incomplete'
        $result.Reason = 'The manifest declares no image files.'
        return [pscustomobject]$result
    }

    $checksumFiles = @(Get-PrimeRepositoryProperty $checksums 'Files')
    foreach ($checksumFile in $checksumFiles) {
        $checksumPath = Get-PrimeRepositoryProperty $checksumFile 'Path'
        $checksumHash = [string](Get-PrimeRepositoryProperty `
                $checksumFile `
                'Sha256')
        if (-not (Test-PrimeRepositoryRelativePath $checksumPath) -or
            $checksumHash -notmatch '^[a-fA-F0-9]{64}$') {
            $result.State = 'Corrupt'
            $result.Reason = 'checksums.json contains an invalid path or SHA-256 value.'
            return [pscustomobject]$result
        }
    }

    foreach ($image in $images) {
        $relativePath = [string](Get-PrimeRepositoryProperty $image 'Path')
        $format = [string](Get-PrimeRepositoryProperty $image 'Format')
        $imageIndex = [UInt32]0
        if (-not [UInt32]::TryParse([string](Get-PrimeRepositoryProperty `
                    $image `
                    'ImageIndex'), [ref]$imageIndex) -or $imageIndex -lt 1) {
            $result.State = 'Corrupt'
            $result.Reason = 'An image index is missing or invalid.'
            return [pscustomobject]$result
        }
        if (-not (Test-PrimeRepositoryRelativePath $relativePath) -or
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
                [string](Get-PrimeRepositoryProperty $_ 'Path') -eq
                $relativePath
            } | Select-Object -First 1)
        if ($checksum.Count -eq 0 -or
            [string](Get-PrimeRepositoryProperty $checksum[0] 'Sha256') `
                -notmatch '^[a-fA-F0-9]{64}$') {
            $result.State = 'Unverified'
            $result.Reason = "No valid recorded checksum exists for: $relativePath"
            return [pscustomobject]$result
        }


        $manifestSize = [UInt64]0
        $checksumSize = [UInt64]0
        if (-not [UInt64]::TryParse([string](Get-PrimeRepositoryProperty `
                    $image `
                    'SizeBytes'), [ref]$manifestSize) -or
            -not [UInt64]::TryParse([string](Get-PrimeRepositoryProperty `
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

function Get-PrimeImageSetStatus {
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

    return Get-PrimeImageSetAssessment `
        -Directory $directory `
        -ExpectedImageSetId $ExpectedImageSetId
}

function Get-PrimeImageCatalog {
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

    $repositories = @(Find-PrimeImageRepository -SearchRoot $RepositoryPath)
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
            $entries.Add((Get-PrimeImageSetAssessment -Directory $directory))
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
        SchemaId = 'evac.image-catalog'
        SchemaVersion = '1.0'
        RepositoryId = $repository.RepositoryId
        RepositoryPath = $repository.RepositoryPath
        GeneratedAtUtc = Get-PrimeUtcNow
        IsDisposable = $true
        Entries = $entries.ToArray()
    }
}

function Get-PrimeImageSetLayout {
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
    $catalog = Get-PrimeImageCatalog -RepositoryPath $RepositoryPath
    $selected = @($catalog.Entries | Where-Object {
            [string]$_.ImageSetId -ieq $ImageSetId.ToString()
        })
    if ($selected.Count -ne 1 -or
            [string]$selected[0].State -ne 'Available') {
        throw 'The explicitly selected Image Set is absent or unavailable.'
    }

    $layout = Read-PrimeRepositoryJson `
        -LiteralPath (Join-Path $selected[0].Path 'layout.json')
    if ((Get-PrimeRepositoryProperty $layout 'SchemaId') -notin
            @('evac.image-set-layout','winpe-recovery.image-set-layout') -or
            (Get-PrimeRepositoryProperty $layout 'SchemaVersion') -ne
            '1.0' -or
            -not ([string](Get-PrimeRepositoryProperty `
                    $layout 'ImageSetId')).Equals(
                $ImageSetId.ToString(),
                [StringComparison]::OrdinalIgnoreCase)) {
        throw 'The selected Image Set layout contract changed or is invalid.'
    }
    return $layout
}

Export-ModuleMember -Function @(
    'Find-PrimeImageRepository'
    'Get-PrimeImageCatalog'
    'Get-PrimeImageSetLayout'
    'Get-PrimeImageSetStatus'
)
