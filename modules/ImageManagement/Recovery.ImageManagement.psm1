#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'


function Get-RecoveryImageProperty {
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


function Resolve-RecoveryImagePath {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Path,

        [string]$BasePath
    )

    $expandedPath = [Environment]::ExpandEnvironmentVariables($Path)
    if (-not [System.IO.Path]::IsPathRooted($expandedPath)) {
        if ([string]::IsNullOrWhiteSpace($BasePath)) {
            $BasePath = (Get-Location).ProviderPath
        }

        $expandedPath = Join-Path $BasePath $expandedPath
    }

    return [System.IO.Path]::GetFullPath($expandedPath)
}


function Test-RecoveryImagePathWithin {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [string]$Directory
    )

    $resolvedPath = [System.IO.Path]::GetFullPath($Path)
    $resolvedDirectory = [System.IO.Path]::GetFullPath($Directory).TrimEnd(
        [System.IO.Path]::DirectorySeparatorChar,
        [System.IO.Path]::AltDirectorySeparatorChar
    )
    $directoryPrefix = $resolvedDirectory + [System.IO.Path]::DirectorySeparatorChar

    return $resolvedPath.StartsWith(
        $directoryPrefix,
        [StringComparison]::OrdinalIgnoreCase
    )
}


function Get-RecoveryImageSha256 {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$LiteralPath
    )

    $stream = $null
    $algorithm = $null
    try {
        $stream = [System.IO.File]::OpenRead($LiteralPath)
        $algorithm = [System.Security.Cryptography.SHA256]::Create()
        $hashBytes = $algorithm.ComputeHash($stream)
        return ([BitConverter]::ToString($hashBytes)).Replace('-', '').ToLowerInvariant()
    }
    finally {
        if ($algorithm) {
            $algorithm.Dispose()
        }

        if ($stream) {
            $stream.Dispose()
        }
    }
}


function Get-RecoveryBuildProfileValue {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Profile,

        [Parameter(Mandatory)]
        [string]$Name
    )

    if (-not $Profile.Contains($Name)) {
        throw "Build profile is missing required property '$Name'."
    }

    return $Profile[$Name]
}


function ConvertTo-RecoveryImageArchitecture {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$Architecture
    )

    if ($null -eq $Architecture) {
        return $null
    }

    switch ([string]$Architecture.ToString().ToLowerInvariant()) {
        '0' { return 'x86' }
        'x86' { return 'x86' }
        '9' { return 'amd64' }
        'amd64' { return 'amd64' }
        'x64' { return 'amd64' }
        '12' { return 'arm64' }
        'arm64' { return 'arm64' }
        default { return $null }
    }
}


function Import-RecoveryWinPEBuildProfile {
    <#
    .SYNOPSIS
    Resolves and validates a repository-owned WinPE build profile.

    .DESCRIPTION
    Reads a PowerShell data file, validates its schema and ordered component
    declarations, and resolves every CAB beneath an explicit operator-supplied
    WinPE optional-component root. The function is read-only and records hashes
    for the profile and every package.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$ProfilePath,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$OptionalComponentRoot
    )

    $resolvedProfile = Resolve-RecoveryImagePath -Path $ProfilePath
    if (-not (Test-Path -LiteralPath $resolvedProfile -PathType Leaf)) {
        throw "WinPE build profile was not found: $resolvedProfile"
    }
    if ([System.IO.Path]::GetExtension($resolvedProfile) -ine '.psd1') {
        throw "WinPE build profile must be a PowerShell data file: $resolvedProfile"
    }

    $resolvedRoot = Resolve-RecoveryImagePath -Path $OptionalComponentRoot
    if (-not (Test-Path -LiteralPath $resolvedRoot -PathType Container)) {
        throw "WinPE optional-component root was not found: $resolvedRoot"
    }

    $profile = Import-PowerShellDataFile -Path $resolvedProfile -ErrorAction Stop
    $schemaVersion = [string](Get-RecoveryBuildProfileValue `
        -Profile $profile -Name 'SchemaVersion')
    $profileId = [string](Get-RecoveryBuildProfileValue `
        -Profile $profile -Name 'Id')
    $architecture = [string](Get-RecoveryBuildProfileValue `
        -Profile $profile -Name 'Architecture')
    $adkVersion = [string](Get-RecoveryBuildProfileValue `
        -Profile $profile -Name 'AdkVersion')
    $imageVersionPrefix = [string](Get-RecoveryBuildProfileValue `
        -Profile $profile -Name 'ImageVersionPrefix')
    $language = [string](Get-RecoveryBuildProfileValue `
        -Profile $profile -Name 'Language')
    $declaredComponents = @(
        Get-RecoveryBuildProfileValue `
            -Profile $profile `
            -Name 'OptionalComponents'
    )

    if ($schemaVersion -ne '1.0') {
        throw "Unsupported WinPE build-profile schema '$schemaVersion'."
    }
    if ($profileId -notmatch '^[a-z0-9][a-z0-9.-]+$') {
        throw "WinPE build-profile ID is invalid: '$profileId'."
    }
    if ($architecture -notin @('amd64', 'arm64')) {
        throw "Unsupported WinPE build-profile architecture '$architecture'."
    }
    if ($adkVersion -notmatch '^\d+\.\d+\.\d+\.\d+$') {
        throw "WinPE build-profile ADK version is invalid: '$adkVersion'."
    }
    if ($imageVersionPrefix -notmatch '^\d+\.\d+\.\d+\.$') {
        throw "WinPE image-version prefix is invalid: '$imageVersionPrefix'."
    }
    if ($language -notmatch '^[a-z]{2}-[A-Z]{2}$') {
        throw "WinPE build-profile language is invalid: '$language'."
    }
    if ($declaredComponents.Count -eq 0) {
        throw 'WinPE build profile must declare at least one optional component.'
    }

    $resolvedComponents = New-Object System.Collections.Generic.List[object]
    $knownPaths = New-Object 'System.Collections.Generic.HashSet[string]' `
        ([StringComparer]::OrdinalIgnoreCase)
    $knownNames = New-Object 'System.Collections.Generic.HashSet[string]' `
        ([StringComparer]::OrdinalIgnoreCase)
    $sequence = 0
    foreach ($declaration in $declaredComponents) {
        if (-not ($declaration -is [System.Collections.IDictionary])) {
            throw 'Every build-profile component must be a data-file dictionary.'
        }

        $sequence++
        $name = [string](Get-RecoveryBuildProfileValue `
            -Profile $declaration -Name 'Name')
        $relativePath = [string](Get-RecoveryBuildProfileValue `
            -Profile $declaration -Name 'RelativePath')
        $packageNamePattern = [string](Get-RecoveryBuildProfileValue `
            -Profile $declaration -Name 'PackageNamePattern')
        $componentLanguage = [string](Get-RecoveryBuildProfileValue `
            -Profile $declaration -Name 'Language')
        $dependencies = @(
            Get-RecoveryBuildProfileValue `
                -Profile $declaration -Name 'DependsOn'
        )

        if ([string]::IsNullOrWhiteSpace($name) -or
                [string]::IsNullOrWhiteSpace($relativePath) -or
                [string]::IsNullOrWhiteSpace($packageNamePattern)) {
            throw "Build-profile component $sequence has an empty required value."
        }
        if ([System.IO.Path]::IsPathRooted($relativePath)) {
            throw "Build-profile component path must be relative: $relativePath"
        }
        $segments = @($relativePath -split '[\\/]')
        if ($segments.Count -eq 0 -or
                @($segments | Where-Object {
                    [string]::IsNullOrWhiteSpace($_) -or $_ -in @('.', '..')
                }).Count -gt 0) {
            throw "Build-profile component path contains traversal: $relativePath"
        }
        if ([System.IO.Path]::GetExtension($relativePath) -ine '.cab') {
            throw "Build-profile component must be a CAB file: $relativePath"
        }
        if ($componentLanguage -and
                -not $componentLanguage.Equals(
                    $language,
                    [StringComparison]::OrdinalIgnoreCase
                )) {
            throw "Component '$name' uses unexpected language '$componentLanguage'."
        }
        if ($knownNames.Contains($name)) {
            throw "Build-profile component name is duplicated: $name"
        }
        foreach ($dependency in $dependencies) {
            if ([string]::IsNullOrWhiteSpace([string]$dependency)) {
                throw "Build-profile component '$name' has an empty dependency."
            }
            if (-not $knownNames.Contains([string]$dependency)) {
                throw "Build-profile component '$name' must follow dependency '$dependency'."
            }
        }
        [void]$knownNames.Add($name)

        $nativeRelativePath = $segments -join `
            [System.IO.Path]::DirectorySeparatorChar
        $componentPath = Resolve-RecoveryImagePath `
            -Path $nativeRelativePath `
            -BasePath $resolvedRoot
        if (-not (Test-RecoveryImagePathWithin `
                    -Path $componentPath `
                    -Directory $resolvedRoot)) {
            throw "Build-profile component escapes its root: $relativePath"
        }
        if (-not $knownPaths.Add($componentPath)) {
            throw "Build-profile component path is duplicated: $relativePath"
        }
        if (-not (Test-Path -LiteralPath $componentPath -PathType Leaf)) {
            throw "Required WinPE optional component was not found: $componentPath"
        }

        $file = Get-Item -LiteralPath $componentPath -ErrorAction Stop
        $resolvedComponents.Add([pscustomobject]@{
                Sequence = $sequence
                Name = $name
                RelativePath = $relativePath
                Path = $componentPath
                SizeBytes = [UInt64]$file.Length
                Sha256 = Get-RecoveryImageSha256 -LiteralPath $componentPath
                PackageNamePattern = $packageNamePattern
                Language = $componentLanguage
                DependsOn = $dependencies
            })
    }

    return [pscustomobject]@{
        SchemaVersion = $schemaVersion
        Id = $profileId
        ProfilePath = $resolvedProfile
        ProfileSha256 = Get-RecoveryImageSha256 -LiteralPath $resolvedProfile
        Architecture = $architecture
        AdkVersion = $adkVersion
        ImageVersionPrefix = $imageVersionPrefix
        Language = $language
        OptionalComponentRoot = $resolvedRoot
        OptionalComponents = $resolvedComponents.ToArray()
    }
}


function Assert-RecoveryBuildProfileImage {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$BuildProfile,

        [Parameter(Mandatory)]
        [object]$Image
    )

    $actualArchitecture = ConvertTo-RecoveryImageArchitecture `
        -Architecture $Image.Architecture
    if ([string]::IsNullOrWhiteSpace($actualArchitecture)) {
        throw "Selected WIM architecture '$($Image.Architecture)' is not recognized."
    }
    if ($actualArchitecture -ne $BuildProfile.Architecture) {
        throw "Selected WIM architecture '$actualArchitecture' does not match build profile '$($BuildProfile.Architecture)'."
    }

    $actualVersion = [string]$Image.Version
    if (-not $actualVersion.StartsWith(
            $BuildProfile.ImageVersionPrefix,
            [StringComparison]::OrdinalIgnoreCase
        )) {
        throw "Selected WIM version '$actualVersion' does not match profile prefix '$($BuildProfile.ImageVersionPrefix)'."
    }

    $imageLanguages = @($Image.Languages | Where-Object { $_ })
    if ($imageLanguages.Count -gt 0 -and
            @($imageLanguages | Where-Object {
                ([string]$_).Equals(
                    $BuildProfile.Language,
                    [StringComparison]::OrdinalIgnoreCase
                )
            }).Count -eq 0) {
        throw "Selected WIM does not contain profile language '$($BuildProfile.Language)'."
    }
}


function Invoke-RecoveryWindowsImageQuery {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$ImagePath
    )

    $command = Get-Command `
        -Name 'Get-WindowsImage' `
        -ErrorAction SilentlyContinue
    if ($null -eq $command) {
        return
    }

    & $command -ImagePath $ImagePath -ErrorAction Stop
}


function Get-RecoveryWimMetadata {
    <#
    .SYNOPSIS
    Returns file provenance and image-index metadata for an explicit WIM.

    .DESCRIPTION
    Reads and hashes a WIM without mounting or modifying it. Image-index
    metadata is queried through Get-WindowsImage when the DISM PowerShell
    provider is available. The caller must supply the WIM path explicitly.

    .PARAMETER ImagePath
    Path to an existing WIM file. ESD and split-WIM servicing are outside the
    initial build-plan contract.

    .PARAMETER SkipHash
    Omits SHA-256 calculation for quick discovery. Build plans always hash the
    source regardless of this switch.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$ImagePath,

        [switch]$SkipHash
    )

    $resolvedPath = Resolve-RecoveryImagePath -Path $ImagePath
    if ([System.IO.Path]::GetExtension($resolvedPath) -ine '.wim') {
        throw "Image path must identify a WIM file: $resolvedPath"
    }

    if (-not (Test-Path -LiteralPath $resolvedPath -PathType Leaf)) {
        throw "WIM file was not found: $resolvedPath"
    }

    $file = Get-Item -LiteralPath $resolvedPath -ErrorAction Stop
    $providerAvailable = $null -ne (
        Get-Command -Name 'Get-WindowsImage' -ErrorAction SilentlyContinue
    )
    $images = New-Object System.Collections.Generic.List[object]

    if ($providerAvailable) {
        foreach ($image in @(Invoke-RecoveryWindowsImageQuery `
                    -ImagePath $resolvedPath)) {
            $images.Add([pscustomobject]@{
                    ImageIndex       = Get-RecoveryImageProperty -InputObject $image -Name 'ImageIndex'
                    ImageName        = Get-RecoveryImageProperty -InputObject $image -Name 'ImageName'
                    ImageDescription = Get-RecoveryImageProperty -InputObject $image -Name 'ImageDescription'
                    ImageSizeBytes   = Get-RecoveryImageProperty -InputObject $image -Name 'ImageSize'
                    Architecture     = Get-RecoveryImageProperty -InputObject $image -Name 'Architecture'
                    Version          = Get-RecoveryImageProperty -InputObject $image -Name 'Version'
                    EditionId        = Get-RecoveryImageProperty -InputObject $image -Name 'EditionId'
                    InstallationType = Get-RecoveryImageProperty -InputObject $image -Name 'InstallationType'
                    Languages        = @(
                        Get-RecoveryImageProperty -InputObject $image -Name 'Languages'
                    )
                    CreatedTime      = Get-RecoveryImageProperty -InputObject $image -Name 'CreatedTime'
                    ModifiedTime     = Get-RecoveryImageProperty -InputObject $image -Name 'ModifiedTime'
                    WIMBoot          = Get-RecoveryImageProperty -InputObject $image -Name 'WIMBoot'
                })
        }
    }

    $sha256 = $null
    if (-not $SkipHash) {
        $sha256 = Get-RecoveryImageSha256 -LiteralPath $resolvedPath
    }

    return [pscustomobject]@{
        InspectedAtUtc    = [DateTime]::UtcNow
        Path              = $resolvedPath
        SizeBytes         = [UInt64]$file.Length
        LastWriteTimeUtc  = $file.LastWriteTimeUtc
        Sha256            = $sha256
        MetadataProvider  = if ($providerAvailable) { 'Get-WindowsImage' } else { $null }
        MetadataAvailable = $providerAvailable
        Images            = $images.ToArray()
    }
}


function New-RecoveryImageBuildPlan {
    <#
    .SYNOPSIS
    Creates a non-mutating plan for assembling a recovery WIM.

    .DESCRIPTION
    Validates explicit paths, hashes the source WIM, inventories payload
    directories, and describes every planned filesystem or WIM mutation. It
    does not create directories, copy files, mount images, or write outputs.

    .PARAMETER SourceWim
    Explicit path to the immutable reference WIM.

    .PARAMETER ImageIndex
    Explicit one-based image index that a future executor would mount.

    .PARAMETER PlatformRoot
    Root containing the launcher and modules payload.

    .PARAMETER WorkRoot
    Future staging root. Defaults beneath the ignored `work` directory.

    .PARAMETER OutputWim
    Future primary WIM output. Defaults beneath `dist`.

    .PARAMETER IncludeIso
    Adds an optional ISO output to the plan. No ISO is planned by default.

    .PARAMETER OutputIso
    Optional ISO output path. Requires IncludeIso.

    .PARAMETER PayloadRelativePath
    Relative path inside the mounted image where the platform payload will be
    copied. The default does not include or assume a drive letter.

    .PARAMETER OptionalComponentPath
    Explicit paths to supplemental locally supplied WinPE CAB files. Components
    are hashed for provenance and are never downloaded.

    .PARAMETER BuildProfile
    Profile returned by Import-RecoveryWinPEBuildProfile. Its required packages
    precede supplemental optional components in the generated plan.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$SourceWim,

        [Parameter(Mandatory)]
        [ValidateRange(1, [int]::MaxValue)]
        [int]$ImageIndex,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$PlatformRoot,

        [string]$WorkRoot,

        [string]$OutputWim,

        [switch]$IncludeIso,

        [string]$OutputIso,

        [ValidateNotNullOrEmpty()]
        [string]$PayloadRelativePath = 'RecoveryPlatform',

        [string[]]$OptionalComponentPath = @(),

        [object]$BuildProfile
    )

    $platformPath = Resolve-RecoveryImagePath -Path $PlatformRoot
    if (-not (Test-Path -LiteralPath $platformPath -PathType Container)) {
        throw "Platform root was not found: $platformPath"
    }

    $launcherPath = Join-Path $platformPath 'launcher'
    $modulesPath = Join-Path $platformPath 'modules'
    if (-not (Test-Path -LiteralPath $launcherPath -PathType Container)) {
        throw "Launcher payload was not found: $launcherPath"
    }
    if (-not (Test-Path -LiteralPath $modulesPath -PathType Container)) {
        throw "Module payload was not found: $modulesPath"
    }

    $sourceMetadata = Get-RecoveryWimMetadata -ImagePath $SourceWim
    $sourcePath = $sourceMetadata.Path

    if ([System.IO.Path]::IsPathRooted($PayloadRelativePath)) {
        throw 'PayloadRelativePath must be relative to the mounted image root.'
    }
    $payloadSegments = @(
        $PayloadRelativePath -split '[\\/]' |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    )
    if ($payloadSegments.Count -eq 0 -or
            @($payloadSegments | Where-Object { $_ -in @('.', '..') }).Count -gt 0) {
        throw 'PayloadRelativePath must not be empty or contain traversal segments.'
    }
    $normalizedPayloadPath = $payloadSegments -join '\'
    if ($normalizedPayloadPath -notmatch `
            '^[A-Za-z0-9._-]+(?:\\[A-Za-z0-9._-]+)*$') {
        throw 'PayloadRelativePath contains unsupported command-shell characters.'
    }

    if ([string]::IsNullOrWhiteSpace($WorkRoot)) {
        $WorkRoot = Join-Path `
            (Join-Path $platformPath 'work') `
            'WinPE-Recovery'
    }
    $workPath = Resolve-RecoveryImagePath `
        -Path $WorkRoot `
        -BasePath $platformPath

    if ([string]::IsNullOrWhiteSpace($OutputWim)) {
        $OutputWim = Join-Path `
            (Join-Path $platformPath 'dist') `
            'WinPE-Recovery.wim'
    }
    $outputWimPath = Resolve-RecoveryImagePath `
        -Path $OutputWim `
        -BasePath $platformPath

    if ([System.IO.Path]::GetExtension($outputWimPath) -ine '.wim') {
        throw "Output WIM path must end in .wim: $outputWimPath"
    }

    if (-not $IncludeIso -and
            -not [string]::IsNullOrWhiteSpace($OutputIso)) {
        throw 'OutputIso requires IncludeIso.'
    }

    $outputIsoPath = $null
    if ($IncludeIso) {
        if ([string]::IsNullOrWhiteSpace($OutputIso)) {
            $OutputIso = Join-Path `
                (Join-Path $platformPath 'dist') `
                'WinPE-Recovery.iso'
        }
        $outputIsoPath = Resolve-RecoveryImagePath `
            -Path $OutputIso `
            -BasePath $platformPath

        if ([System.IO.Path]::GetExtension($outputIsoPath) -ine '.iso') {
            throw "Output ISO path must end in .iso: $outputIsoPath"
        }
    }

    $stagingPath = Join-Path $workPath 'staging'
    $mountPath = Join-Path $workPath 'mount'
    $stagedWimPath = Join-Path $stagingPath 'working.wim'
    $mountedPayloadPath = Join-Path $mountPath $normalizedPayloadPath
    $startnetPath = Join-Path `
        (Join-Path `
            (Join-Path $mountPath 'Windows') `
            'System32') `
        'startnet.cmd'
    $provenancePath = $outputWimPath + '.provenance.json'

    $comparison = [StringComparison]::OrdinalIgnoreCase
    foreach ($generatedPath in @(
            $workPath
            $stagingPath
            $mountPath
            $stagedWimPath
            $outputWimPath
            $provenancePath
            $outputIsoPath
        )) {
        if ($generatedPath -and $sourcePath.Equals($generatedPath, $comparison)) {
            throw "A generated path must not overwrite the source WIM: $sourcePath"
        }
    }

    if (Test-RecoveryImagePathWithin -Path $sourcePath -Directory $workPath) {
        throw "The source WIM must not be located beneath the working root: $workPath"
    }
    if ($platformPath.Equals($workPath, $comparison) -or
            (Test-RecoveryImagePathWithin `
                -Path $platformPath `
                -Directory $workPath)) {
        throw "The working root must not contain the platform source: $workPath"
    }
    if (Test-RecoveryImagePathWithin `
            -Path $outputWimPath `
            -Directory $mountPath) {
        throw "The output WIM must not be located beneath the mount path: $mountPath"
    }
    if (Test-RecoveryImagePathWithin `
            -Path $outputWimPath `
            -Directory $workPath) {
        throw "The output WIM must not be located beneath the working root: $workPath"
    }
    if (Test-RecoveryImagePathWithin `
            -Path $provenancePath `
            -Directory $workPath) {
        throw "The provenance output must not be located beneath the working root: $workPath"
    }
    if ($outputIsoPath -and
            (Test-RecoveryImagePathWithin `
                -Path $outputIsoPath `
                -Directory $mountPath)) {
        throw "The output ISO must not be located beneath the mount path: $mountPath"
    }
    if ($outputIsoPath -and
            (Test-RecoveryImagePathWithin `
                -Path $outputIsoPath `
                -Directory $workPath)) {
        throw "The output ISO must not be located beneath the working root: $workPath"
    }

    $generatedFiles = @(
        $stagedWimPath
        $outputWimPath
        $provenancePath
        $outputIsoPath
    ) |
        Where-Object { $_ }
    for ($left = 0; $left -lt $generatedFiles.Count; $left++) {
        for ($right = $left + 1; $right -lt $generatedFiles.Count; $right++) {
            if ($generatedFiles[$left].Equals(
                    $generatedFiles[$right],
                    $comparison
                )) {
                throw "Generated file paths must be distinct: $($generatedFiles[$left])"
            }
        }
    }

    $indexValidated = $false
    if ($sourceMetadata.MetadataAvailable) {
        $matchingImage = @(
            $sourceMetadata.Images |
                Where-Object { $_.ImageIndex -eq $ImageIndex }
        )
        if ($matchingImage.Count -eq 0) {
            throw "Image index $ImageIndex was not found in '$sourcePath'."
        }
        if ($null -ne $BuildProfile) {
            Assert-RecoveryBuildProfileImage `
                -BuildProfile $BuildProfile `
                -Image $matchingImage[0]
        }
        $indexValidated = $true
    }

    $modulePayloads = @(
        Get-ChildItem `
            -LiteralPath $modulesPath `
            -Directory `
            -ErrorAction Stop |
            Sort-Object -Property Name |
            ForEach-Object { $_.FullName }
    )

    $optionalComponents = New-Object System.Collections.Generic.List[object]
    $componentNumber = 0
    $componentInputs = New-Object System.Collections.Generic.List[object]
    if ($null -ne $BuildProfile) {
        foreach ($profileComponent in @($BuildProfile.OptionalComponents)) {
            $componentInputs.Add([pscustomobject]@{
                    Path = $profileComponent.Path
                    IsProfileComponent = $true
                    ProfileName = $profileComponent.Name
                    PackageNamePattern = $profileComponent.PackageNamePattern
                    ExpectedArchitecture = $BuildProfile.Architecture
                    ExpectedLanguage = $profileComponent.Language
                    ExpectedVersionPrefix = $BuildProfile.ImageVersionPrefix
                })
        }
    }
    foreach ($componentPath in $OptionalComponentPath) {
        $componentInputs.Add([pscustomobject]@{
                Path = $componentPath
                IsProfileComponent = $false
                ProfileName = $null
                PackageNamePattern = $null
                ExpectedArchitecture = $null
                ExpectedLanguage = $null
                ExpectedVersionPrefix = $null
            })
    }

    $plannedComponentPaths = New-Object 'System.Collections.Generic.HashSet[string]' `
        ([StringComparer]::OrdinalIgnoreCase)
    foreach ($componentInput in $componentInputs) {
        $componentNumber++
        $resolvedComponentPath = Resolve-RecoveryImagePath `
            -Path $componentInput.Path `
            -BasePath $platformPath
        if ([System.IO.Path]::GetExtension($resolvedComponentPath) -ine '.cab') {
            throw "Optional component must be a CAB file: $resolvedComponentPath"
        }
        if (-not (Test-Path -LiteralPath $resolvedComponentPath -PathType Leaf)) {
            throw "Optional component was not found: $resolvedComponentPath"
        }
        if (-not $plannedComponentPaths.Add($resolvedComponentPath)) {
            throw "Optional component was supplied more than once: $resolvedComponentPath"
        }

        $component = Get-Item -LiteralPath $resolvedComponentPath -ErrorAction Stop
        $stagedComponentName = '{0:D3}-{1}' -f `
            $componentNumber,
            $component.Name
        $optionalComponents.Add([pscustomobject]@{
                Path       = $resolvedComponentPath
                StagedPath = Join-Path `
                    (Join-Path $workPath 'components') `
                    $stagedComponentName
                SizeBytes  = [UInt64]$component.Length
                Sha256     = Get-RecoveryImageSha256 `
                    -LiteralPath $resolvedComponentPath
                IsProfileComponent = $componentInput.IsProfileComponent
                ProfileName = $componentInput.ProfileName
                PackageNamePattern = $componentInput.PackageNamePattern
                ExpectedArchitecture = $componentInput.ExpectedArchitecture
                ExpectedLanguage = $componentInput.ExpectedLanguage
                ExpectedVersionPrefix = $componentInput.ExpectedVersionPrefix
            })
    }

    $mutations = New-Object System.Collections.Generic.List[object]
    $sequence = 0
    $sequence++
    $mutations.Add([pscustomobject]@{
            Sequence = $sequence
            Action   = 'CreateWorkingDirectories'
            Source   = $null
            Target   = $workPath
        })
    $sequence++
    $mutations.Add([pscustomobject]@{
            Sequence = $sequence
            Action   = 'CopySourceWim'
            Source   = $sourcePath
            Target   = $stagedWimPath
        })
    foreach ($component in $optionalComponents) {
        $sequence++
        $mutations.Add([pscustomobject]@{
                Sequence = $sequence
                Action   = 'CopyOptionalComponent'
                Source   = $component.Path
                Target   = $component.StagedPath
            })
    }

    $sequence++
    $mutations.Add([pscustomobject]@{
            Sequence = $sequence
            Action   = 'MountStagedWim'
            Source   = $stagedWimPath
            Target   = $mountPath
        })
    foreach ($component in $optionalComponents) {
        $sequence++
        $mutations.Add([pscustomobject]@{
                Sequence = $sequence
                Action   = 'AddOptionalComponent'
                Source   = $component.StagedPath
                Target   = $mountPath
            })
    }

    $sequence++
    $mutations.Add([pscustomobject]@{
            Sequence = $sequence
            Action   = 'CopyPlatformPayload'
            Source   = $platformPath
            Target   = $mountedPayloadPath
        })
    $sequence++
    $mutations.Add([pscustomobject]@{
            Sequence = $sequence
            Action   = 'ConfigureWinPEStartup'
            Source   = $launcherPath
            Target   = $startnetPath
        })
    $sequence++
    $mutations.Add([pscustomobject]@{
            Sequence = $sequence
            Action   = 'CommitAndUnmountStagedWim'
            Source   = $mountPath
            Target   = $stagedWimPath
        })
    $outputDirectory = [System.IO.Path]::GetDirectoryName($outputWimPath)
    if (-not (Test-Path -LiteralPath $outputDirectory -PathType Container)) {
        $sequence++
        $mutations.Add([pscustomobject]@{
                Sequence = $sequence
                Action   = 'CreateOutputDirectory'
                Source   = $null
                Target   = $outputDirectory
            })
    }
    $sequence++
    $mutations.Add([pscustomobject]@{
            Sequence = $sequence
            Action   = if (Test-Path -LiteralPath $outputWimPath) {
                'ReplaceOutputWim'
            }
            else {
                'WriteOutputWim'
            }
            Source   = $stagedWimPath
            Target   = $outputWimPath
        })
    $sequence++
    $mutations.Add([pscustomobject]@{
            Sequence = $sequence
            Action   = if (Test-Path -LiteralPath $provenancePath) {
                'ReplaceProvenanceManifest'
            }
            else {
                'WriteProvenanceManifest'
            }
            Source   = $outputWimPath
            Target   = $provenancePath
        })

    if ($IncludeIso) {
        $isoDirectory = [System.IO.Path]::GetDirectoryName($outputIsoPath)
        if (-not $isoDirectory.Equals(
                $outputDirectory,
                [StringComparison]::OrdinalIgnoreCase
            ) -and
                -not (Test-Path `
                    -LiteralPath $isoDirectory `
                    -PathType Container)) {
            $sequence++
            $mutations.Add([pscustomobject]@{
                    Sequence = $sequence
                    Action   = 'CreateIsoOutputDirectory'
                    Source   = $null
                    Target   = $isoDirectory
                })
        }
        $sequence++
        $mutations.Add([pscustomobject]@{
                Sequence = $sequence
                Action   = if (Test-Path -LiteralPath $outputIsoPath) {
                    'ReplaceOutputIso'
                }
                else {
                    'WriteOutputIso'
                }
                Source   = $outputWimPath
                Target   = $outputIsoPath
            })
    }

    $warnings = New-Object System.Collections.Generic.List[string]
    if (-not $indexValidated) {
        $warnings.Add(
            'The image index could not be validated because Get-WindowsImage is unavailable. Execution must validate it before mounting.'
        )
    }
    if (Test-Path -LiteralPath $outputWimPath) {
        $warnings.Add('The planned WIM output already exists and would be replaced.')
    }
    if (Test-Path -LiteralPath $provenancePath) {
        $warnings.Add('The planned provenance manifest already exists and would be replaced.')
    }
    if ($outputIsoPath -and (Test-Path -LiteralPath $outputIsoPath)) {
        $warnings.Add('The planned ISO output already exists and would be replaced.')
    }

    return [pscustomobject]@{
        PlanId                  = [Guid]::NewGuid()
        CreatedAtUtc            = [DateTime]::UtcNow
        IsReadOnlyPlan          = $true
        RequiresConfirmation    = $true
        SourceWim               = $sourceMetadata
        SourceMustRemainUnchanged = $true
        ImageIndex              = $ImageIndex
        ImageIndexValidated     = $indexValidated
        PlatformRoot            = $platformPath
        LauncherPayload         = $launcherPath
        ModulePayloads          = $modulePayloads
        PayloadRelativePath     = $normalizedPayloadPath
        MountedPayloadPath      = $mountedPayloadPath
        StartnetPath            = $startnetPath
        BuildProfile            = $BuildProfile
        OptionalComponents      = $optionalComponents.ToArray()
        WorkRoot                = $workPath
        StagedWim               = $stagedWimPath
        MountPath               = $mountPath
        OutputWim               = $outputWimPath
        ProvenancePath          = $provenancePath
        OutputIso               = $outputIsoPath
        PlannedMutations        = $mutations.ToArray()
        Warnings                = $warnings.ToArray()
    }
}


Export-ModuleMember -Function @(
    'Assert-RecoveryBuildProfileImage'
    'Get-RecoveryWimMetadata'
    'Import-RecoveryWinPEBuildProfile'
    'New-RecoveryImageBuildPlan'
)
