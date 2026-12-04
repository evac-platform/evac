#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:ScoutBuildRepositoryRoot = [System.IO.Path]::GetFullPath(
    (Join-Path $PSScriptRoot '..')
)

$script:PrimeMandatoryWinPEComponents = @(
    'WinPE-WMI'
    'WinPE-NetFX'
    'WinPE-Scripting'
    'WinPE-PowerShell'
    'WinPE-DismCmdlets'
    'WinPE-StorageWMI'
)

$imageManagementModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'src/ImageManagement/Prime.ImageManagement.psd1'
Import-Module $imageManagementModule -ErrorAction Stop
Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'src/Browser/Prime.Browser.psd1') -ErrorAction Stop
Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'src/Wlan/Prime.Wlan.psd1') -ErrorAction Stop
Import-Module (Join-Path $PSScriptRoot 'Scout.BuildElevationBroker.psm1') `
    -Force -ErrorAction Stop


function Resolve-ScoutImagePath {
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


function Test-ScoutImagePathWithin {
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


function Get-ScoutImageSha256 {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$LiteralPath
    )

    $stream = $null
    $algorithm = $null
    try {
        $stream = [System.IO.FileStream]::new($LiteralPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read, 1048576, [System.IO.FileOptions]::SequentialScan)
        $algorithm = [System.Security.Cryptography.SHA256]::Create()
        $hashBytes = (Get-LargeStreamHashBytes -Stream $stream -Algorithm $algorithm)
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


function Get-ScoutBuildPayloadFiles {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$LauncherPath,

        [Parameter(Mandatory)]
        [string]$RuntimeSourcePath,
        [string]$ChromiumRoot,
        [string]$ExplorerPlusPlusRoot,
        [string]$WlanRoot
    )

    $records = New-Object System.Collections.Generic.List[object]
    $roots = @(
            [pscustomobject]@{ Prefix = 'launcher'; Path = $LauncherPath }
            [pscustomobject]@{ Prefix = 'src'; Path = $RuntimeSourcePath }
        )
    if ($ExplorerPlusPlusRoot) { $roots += [pscustomobject]@{Prefix='tools/explorerplusplus';Path=$ExplorerPlusPlusRoot} }
    if ($ChromiumRoot) { $roots += [pscustomobject]@{Prefix='tools/chromium';Path=$ChromiumRoot} }
    if ($WlanRoot) { $roots += [pscustomobject]@{Prefix='tools/wlan';Path=$WlanRoot} }
    foreach ($root in $roots) {
        $rootPath = [System.IO.Path]::GetFullPath($root.Path).TrimEnd(
            [System.IO.Path]::DirectorySeparatorChar,
            [System.IO.Path]::AltDirectorySeparatorChar
        )
        foreach ($file in @(Get-ChildItem `
                    -LiteralPath $rootPath `
                    -File `
                    -Recurse `
                    -Force `
                    -ErrorAction Stop | Sort-Object -Property FullName)) {
            if (($file.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw "Runtime payload must not contain a reparse point: $($file.FullName)"
            }
            $relative = $file.FullName.Substring($rootPath.Length).TrimStart(
                [System.IO.Path]::DirectorySeparatorChar,
                [System.IO.Path]::AltDirectorySeparatorChar
            ) -replace '\\', '/'
            $records.Add([pscustomobject][ordered]@{
                    RelativePath = ('{0}/{1}' -f $root.Prefix, $relative)
                    SizeBytes = [UInt64]$file.Length
                    Sha256 = Get-ScoutImageSha256 -LiteralPath $file.FullName
                    SourcePath = $file.FullName
                })
        }
    }
    return $records.ToArray()
}


function Get-ScoutBuildIdentity {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$PlatformPath,

        [string]$PlatformVersion,

        [string]$GitCommit
    )

    if ([string]::IsNullOrWhiteSpace($PlatformVersion)) {
        $configurationPath = Join-Path $PlatformPath 'launcher/config.psd1'
        if (Test-Path -LiteralPath $configurationPath -PathType Leaf) {
            $configuration = Import-PowerShellDataFile -Path $configurationPath
            if ($configuration.Contains('Platform')) {
                $PlatformVersion = [string]$configuration.Platform.Version
            }
        }
    }
    if ([string]::IsNullOrWhiteSpace($PlatformVersion)) {
        $PlatformVersion = '0.0.0-development'
    }

    $sourceTreeDirty = $null
    $sourceTreeStatus = [pscustomobject][ordered]@{
        StatusAvailable = $false
        ModifiedTrackedCount = $null
        UntrackedCount = $null
        ChangedPaths = @()
        ChangedPathsTruncated = $false
    }
    # Release sets have no .git. The protected, verified manifest binds their
    # provenance to the committed release source rather than the Builder tree.
    $releaseManifestPath = Join-Path $PlatformPath 'script-set.json'
    if ((Test-Path -LiteralPath $releaseManifestPath) -and [string]::IsNullOrWhiteSpace($GitCommit)) {
        $releaseManifest = Get-Content -LiteralPath $releaseManifestPath -Raw | ConvertFrom-Json
        if ($releaseManifest.Version -cne $PlatformVersion -or $releaseManifest.SourceCommit -cnotmatch '^[a-f0-9]{40}$') {
            throw 'Release script provenance does not match the selected payload.'
        }
        $GitCommit = $releaseManifest.SourceCommit
    }
    $gitRoot = $script:ScoutBuildRepositoryRoot
    $gitMetadataPath = Join-Path $gitRoot '.git'
    $gitRepositoryAvailable = Test-Path -LiteralPath $gitMetadataPath
    if ([string]::IsNullOrWhiteSpace($GitCommit)) {
        $GitCommit = [Environment]::GetEnvironmentVariable('GITHUB_SHA')
    }
    if ([string]::IsNullOrWhiteSpace($GitCommit) -and
            $gitRepositoryAvailable) {
        $git = Get-Command -Name git -ErrorAction SilentlyContinue
        if ($null -ne $git) {
            $candidate = @(& $git.Source -C $gitRoot rev-parse HEAD 2>$null)
            if ($LASTEXITCODE -eq 0 -and $candidate.Count -eq 1) {
                $GitCommit = [string]$candidate[0]
            }
        }
    }
    $gitCommand = Get-Command -Name git -ErrorAction SilentlyContinue
    if ($null -ne $gitCommand -and $gitRepositoryAvailable) {
        $status = @(& $gitCommand.Source `
                -C $gitRoot `
                status --porcelain=v1 --untracked-files=normal 2>$null)
        if ($LASTEXITCODE -eq 0) {
            $sourceTreeDirty = $status.Count -gt 0
            $tracked = @($status | Where-Object { $_ -notmatch '^\?\?' })
            $untracked = @($status | Where-Object { $_ -match '^\?\?' })
            $allPaths = @($status | ForEach-Object {
                    $path = if ([string]$_.Length -gt 3) {
                        [string]$_.Substring(3)
                    }
                    else { [string]$_ }
                    if ($path -match ' -> (?<Destination>.+)$') {
                        $path = $Matches.Destination
                    }
                    $path.Trim('"') -replace '\\', '/'
                } | Sort-Object -Unique)
            $sourceTreeStatus = [pscustomobject][ordered]@{
                StatusAvailable = $true
                ModifiedTrackedCount = $tracked.Count
                UntrackedCount = $untracked.Count
                ChangedPaths = @($allPaths | Select-Object -First 50)
                ChangedPathsTruncated = $allPaths.Count -gt 50
            }
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($GitCommit) -and
            $GitCommit -notmatch '^[a-fA-F0-9]{40}$') {
        throw "GitCommit must be a full 40-character commit ID: '$GitCommit'."
    }

    return [pscustomobject][ordered]@{
        PlatformVersion = $PlatformVersion
        GitCommit = $GitCommit
        SourceTreeDirty = $sourceTreeDirty
        SourceTreeStatus = $sourceTreeStatus
    }
}


function Get-ScoutBuildProfileValue {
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


function ConvertTo-ScoutImageArchitecture {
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


function Import-ScoutWinPEBuildProfile {
    <#
    .SYNOPSIS
    Resolves and validates a repository-owned WinPE build profile.

    .DESCRIPTION
    Reads a PowerShell data file, validates its schema and ordered component
    declarations, and resolves every CAB beneath an explicit operator-supplied
    WinPE optional-component root. The function is read-only and records hashes
    for the profile and every package. AllowMissingPackages is reserved for
    read-only qualification reporting; such a profile cannot be used to create
    a build plan.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$ProfilePath,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$OptionalComponentRoot,

        [switch]$AllowMissingPackages
    )

    $resolvedProfile = Resolve-ScoutImagePath -Path $ProfilePath
    if (-not (Test-Path -LiteralPath $resolvedProfile -PathType Leaf)) {
        throw "WinPE build profile was not found: $resolvedProfile"
    }
    if ([System.IO.Path]::GetExtension($resolvedProfile) -ine '.psd1') {
        throw "WinPE build profile must be a PowerShell data file: $resolvedProfile"
    }

    $resolvedRoot = Resolve-ScoutImagePath -Path $OptionalComponentRoot
    if (-not (Test-Path -LiteralPath $resolvedRoot -PathType Container) -and
            -not $AllowMissingPackages) {
        throw "WinPE optional-component root was not found: $resolvedRoot"
    }

    $profile = Import-PowerShellDataFile -Path $resolvedProfile -ErrorAction Stop
    $schemaVersion = [string](Get-ScoutBuildProfileValue `
        -Profile $profile -Name 'SchemaVersion')
    $profileId = [string](Get-ScoutBuildProfileValue `
        -Profile $profile -Name 'Id')
    $profileVersion = [string](Get-ScoutBuildProfileValue `
        -Profile $profile -Name 'ProfileVersion')
    $architecture = [string](Get-ScoutBuildProfileValue `
        -Profile $profile -Name 'Architecture')
    $adkVersion = [string](Get-ScoutBuildProfileValue `
        -Profile $profile -Name 'AdkVersion')
    $imageVersionPrefix = [string](Get-ScoutBuildProfileValue `
        -Profile $profile -Name 'ImageVersionPrefix')
    $language = [string](Get-ScoutBuildProfileValue `
        -Profile $profile -Name 'Language')
    $requiredComponents = @(
        Get-ScoutBuildProfileValue `
            -Profile $profile `
            -Name 'RequiredComponents'
    )
    $declaredComponents = @(
        Get-ScoutBuildProfileValue `
            -Profile $profile `
            -Name 'OptionalComponents'
    )

    if ($schemaVersion -ne '1.1') {
        throw "Unsupported WinPE build-profile schema '$schemaVersion'."
    }
    if ($profileId -notmatch '^[a-z0-9][a-z0-9.-]+$') {
        throw "WinPE build-profile ID is invalid: '$profileId'."
    }
    if ($profileVersion -notmatch '^\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.-]+)?$') {
        throw "WinPE build-profile version is invalid: '$profileVersion'."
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
    if ($requiredComponents.Count -ne $script:PrimeMandatoryWinPEComponents.Count) {
        throw 'WinPE build profile must declare the complete mandatory PowerShell component baseline.'
    }
    for ($requiredIndex = 0;
            $requiredIndex -lt $script:PrimeMandatoryWinPEComponents.Count;
            $requiredIndex++) {
        if (-not ([string]$requiredComponents[$requiredIndex]).Equals(
                $script:PrimeMandatoryWinPEComponents[$requiredIndex],
                [StringComparison]::OrdinalIgnoreCase
            )) {
            throw 'WinPE build profile must declare the complete mandatory PowerShell component baseline in dependency-safe order.'
        }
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
        $name = [string](Get-ScoutBuildProfileValue `
            -Profile $declaration -Name 'Name')
        $relativePath = [string](Get-ScoutBuildProfileValue `
            -Profile $declaration -Name 'RelativePath')
        $packageNamePattern = [string](Get-ScoutBuildProfileValue `
            -Profile $declaration -Name 'PackageNamePattern')
        $componentLanguage = [string](Get-ScoutBuildProfileValue `
            -Profile $declaration -Name 'Language')
        $dependencies = @(
            Get-ScoutBuildProfileValue `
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
        $componentPath = Resolve-ScoutImagePath `
            -Path $nativeRelativePath `
            -BasePath $resolvedRoot
        if (-not (Test-ScoutImagePathWithin `
                    -Path $componentPath `
                    -Directory $resolvedRoot)) {
            throw "Build-profile component escapes its root: $relativePath"
        }
        if (-not $knownPaths.Add($componentPath)) {
            throw "Build-profile component path is duplicated: $relativePath"
        }
        $componentExists = Test-Path -LiteralPath $componentPath -PathType Leaf
        if (-not $componentExists -and -not $AllowMissingPackages) {
            throw "Required WinPE optional component was not found: $componentPath"
        }

        $file = $null
        if ($componentExists) {
            $file = Get-Item -LiteralPath $componentPath -ErrorAction Stop
        }
        $resolvedComponents.Add([pscustomobject]@{
                Sequence = $sequence
                Name = $name
                RelativePath = $relativePath
                Path = $componentPath
                Exists = $componentExists
                SizeBytes = $(if ($componentExists) {
                        [UInt64]$file.Length
                    }
                    else {
                        [UInt64]0
                    })
                Sha256 = $(if ($componentExists) {
                        Get-ScoutImageSha256 -LiteralPath $componentPath
                    }
                    else {
                        $null
                    })
                PackageNamePattern = $packageNamePattern
                Language = $componentLanguage
                DependsOn = $dependencies
            })
    }

    foreach ($requiredName in $script:PrimeMandatoryWinPEComponents) {
        $neutral = @($resolvedComponents | Where-Object {
                $_.Name.Equals($requiredName, [StringComparison]::OrdinalIgnoreCase)
            })
        $localizedName = '{0}-{1}' -f $requiredName, $language
        $localized = @($resolvedComponents | Where-Object {
                $_.Name.Equals($localizedName, [StringComparison]::OrdinalIgnoreCase)
            })
        if ($neutral.Count -ne 1 -or $localized.Count -ne 1) {
            throw "Mandatory WinPE component '$requiredName' requires one neutral and one '$language' package."
        }
        if ($localized[0].Sequence -ne ($neutral[0].Sequence + 1)) {
            throw "Mandatory WinPE component '$requiredName' must be immediately followed by its '$language' package."
        }
    }

    return [pscustomobject]@{
        SchemaVersion = $schemaVersion
        Id = $profileId
        ProfileVersion = $profileVersion
        ProfilePath = $resolvedProfile
        ProfileSha256 = Get-ScoutImageSha256 -LiteralPath $resolvedProfile
        Architecture = $architecture
        AdkVersion = $adkVersion
        ImageVersionPrefix = $imageVersionPrefix
        Language = $language
        RequiredComponents = $script:PrimeMandatoryWinPEComponents
        OptionalComponentRoot = $resolvedRoot
        OptionalComponents = $resolvedComponents.ToArray()
        AllPackagesPresent = @($resolvedComponents | Where-Object {
                -not $_.Exists
            }).Count -eq 0
    }
}


function Assert-ScoutBuildProfileImage {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$BuildProfile,

        [Parameter(Mandatory)]
        [object]$Image
    )

    $actualArchitecture = ConvertTo-ScoutImageArchitecture `
        -Architecture $Image.Architecture
    if ([string]::IsNullOrWhiteSpace($actualArchitecture)) {
        throw "Selected WIM architecture '$($Image.Architecture)' is not recognized."
    }
    if ($actualArchitecture -ne $BuildProfile.Architecture) {
        throw "Selected WIM architecture '$actualArchitecture' does not match build profile '$($BuildProfile.Architecture)'."
    }

    # The elevation broker's dism.exe /Get-WimInfo reports a bare three-part
    # build number (e.g. '10.0.26100') with no revision/UBR component, unlike
    # the four-part version Get-WindowsImage returns. Accept either an exact
    # build-number match or a full version starting with the profile prefix.
    $actualVersion = [string]$Image.Version
    $expectedPrefix = [string]$BuildProfile.ImageVersionPrefix
    $versionMatches = $actualVersion.StartsWith(
            $expectedPrefix,
            [StringComparison]::OrdinalIgnoreCase
        ) -or
        $actualVersion.Equals(
            $expectedPrefix.TrimEnd('.'),
            [StringComparison]::OrdinalIgnoreCase
        )
    if (-not $versionMatches) {
        throw "Selected WIM version '$actualVersion' does not match profile prefix '$expectedPrefix'."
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


function New-ScoutImageBuildPlan {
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
    Profile returned by Import-ScoutWinPEBuildProfile. Its required packages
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

        [string]$ChromiumRoot,
        [string]$ExplorerPlusPlusRoot,

        [string]$WlanRoot,

        [switch]$IncludeWifi,

        [ValidateNotNullOrEmpty()]
        [string]$PayloadRelativePath = 'EVAC',

        [string[]]$OptionalComponentPath = @(),

        [object]$BuildProfile,

        [string]$PlatformVersion,

        [string]$GitCommit
    )

    $platformPath = Resolve-ScoutImagePath -Path $PlatformRoot
    if (-not (Test-Path -LiteralPath $platformPath -PathType Container)) {
        throw "Platform root was not found: $platformPath"
    }

    $launcherPath = Join-Path $platformPath 'launcher'
    $modulesPath = Join-Path $platformPath 'src'
    if (-not (Test-Path -LiteralPath $launcherPath -PathType Container)) {
        throw "Launcher payload was not found: $launcherPath"
    }
    if (-not (Test-Path -LiteralPath $modulesPath -PathType Container)) {
        throw "Runtime source payload was not found: $modulesPath"
    }

    $sourceMetadata = Get-ScoutBrokerWimMetadata -ImagePath $SourceWim
    $sourcePath = $sourceMetadata.Path

    if ($null -ne $BuildProfile) {
        $allPackagesPresentProperty =
            $BuildProfile.PSObject.Properties['AllPackagesPresent']
        if ($null -ne $allPackagesPresentProperty -and
                -not [bool]$allPackagesPresentProperty.Value) {
            throw 'A qualification-only build profile with missing packages cannot be used to create a build plan.'
        }
    }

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

    $buildIdentity = Get-ScoutBuildIdentity `
        -PlatformPath $platformPath `
        -PlatformVersion $PlatformVersion `
        -GitCommit $GitCommit
    $artifactBaseName = 'EVAC-Scout'
    if ($buildIdentity.PlatformVersion -match '^\d+\.\d+\.\d+(?:\.\d+)?$') {
        $artifactBaseName += '-'+$buildIdentity.PlatformVersion
    }

    if ([string]::IsNullOrWhiteSpace($WorkRoot)) {
        $WorkRoot = Join-Path `
            (Join-Path $platformPath 'work') `
            'EVAC-Scout'
    }
    $workPath = Resolve-ScoutImagePath `
        -Path $WorkRoot `
        -BasePath $platformPath

    if ([string]::IsNullOrWhiteSpace($OutputWim)) {
        $OutputWim = Join-Path `
            (Join-Path $platformPath 'dist') `
            ($artifactBaseName+'.wim')
    }
    $outputWimPath = Resolve-ScoutImagePath `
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
                ($artifactBaseName+'.iso')
        }
        $outputIsoPath = Resolve-ScoutImagePath `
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
    $runtimeBuildIdentityPath = Join-Path `
        $mountedPayloadPath `
        'build-provenance.json'
    $provenancePath = $outputWimPath + '.provenance.json'
    $checksumPath = $outputWimPath + '.sha256'

    $comparison = [StringComparison]::OrdinalIgnoreCase
    foreach ($generatedPath in @(
            $workPath
            $stagingPath
            $mountPath
            $stagedWimPath
            $outputWimPath
            $provenancePath
            $checksumPath
            $outputIsoPath
        )) {
        if ($generatedPath -and $sourcePath.Equals($generatedPath, $comparison)) {
            throw "A generated path must not overwrite the source WIM: $sourcePath"
        }
    }

    if (Test-ScoutImagePathWithin -Path $sourcePath -Directory $workPath) {
        throw "The source WIM must not be located beneath the working root: $workPath"
    }
    if ($platformPath.Equals($workPath, $comparison) -or
            (Test-ScoutImagePathWithin `
                -Path $platformPath `
                -Directory $workPath)) {
        throw "The working root must not contain the platform source: $workPath"
    }
    if (Test-ScoutImagePathWithin `
            -Path $outputWimPath `
            -Directory $mountPath) {
        throw "The output WIM must not be located beneath the mount path: $mountPath"
    }
    if (Test-ScoutImagePathWithin `
            -Path $outputWimPath `
            -Directory $workPath) {
        throw "The output WIM must not be located beneath the working root: $workPath"
    }
    if (Test-ScoutImagePathWithin `
            -Path $provenancePath `
            -Directory $workPath) {
        throw "The provenance output must not be located beneath the working root: $workPath"
    }
    if (Test-ScoutImagePathWithin `
            -Path $checksumPath `
            -Directory $workPath) {
        throw "The checksum output must not be located beneath the working root: $workPath"
    }
    if ($outputIsoPath -and
            (Test-ScoutImagePathWithin `
                -Path $outputIsoPath `
                -Directory $mountPath)) {
        throw "The output ISO must not be located beneath the mount path: $mountPath"
    }
    if ($outputIsoPath -and
            (Test-ScoutImagePathWithin `
                -Path $outputIsoPath `
                -Directory $workPath)) {
        throw "The output ISO must not be located beneath the working root: $workPath"
    }

    $generatedFiles = @(
        $stagedWimPath
        $outputWimPath
        $provenancePath
        $checksumPath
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
            Assert-ScoutBuildProfileImage `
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
    $chromiumPath = $null
    if (-not [string]::IsNullOrWhiteSpace($ChromiumRoot)) {
        $browser = Get-PrimeChromiumPackage -Root (Resolve-ScoutImagePath -Path $ChromiumRoot -BasePath $platformPath)
        $chromiumPath = $browser.Root
        if (Test-ScoutImagePathWithin -Path $chromiumPath -Directory $workPath) {
            throw 'The prepared browser must be outside the disposable build workspace.'
        }
    }
    $wlanPath = $null
    if (-not [string]::IsNullOrWhiteSpace($WlanRoot)) {
        $wlan = Get-PrimeWlanPackage -Root (Resolve-ScoutImagePath -Path $WlanRoot -BasePath $platformPath)
        $wlanPath = $wlan.Root
        if (Test-ScoutImagePathWithin -Path $wlanPath -Directory $workPath) {
            throw 'The prepared WLAN package must be outside the disposable build workspace.'
        }
    }
    $explorerPlusPlusPath = $null
    if (-not [string]::IsNullOrWhiteSpace($ExplorerPlusPlusRoot)) {
        $explorerPlusPlusPath = Resolve-ScoutImagePath -Path $ExplorerPlusPlusRoot -BasePath $platformPath
        if (Test-ScoutImagePathWithin -Path $explorerPlusPlusPath -Directory $workPath) {
            throw 'The prepared Explorer++ package must be outside the disposable build workspace.'
        }
        $manifestPath = Join-Path $explorerPlusPlusPath 'explorerplusplus-package.json'
        $manifest = Get-Content -LiteralPath $manifestPath -Raw -ErrorAction Stop | ConvertFrom-Json
        $tag = [string]$manifest.Tag
        $upstream = 'https://github.com/derceg/explorerplusplus'
        if ($tag -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,100}$' -or
                $manifest.ArchiveUrl -cne "$upstream/releases/download/$tag/explorerpp_x64.zip" -or
                $manifest.SourceUrl -cne "$upstream/tree/$tag" -or
                $manifest.ArchiveSha256 -notmatch '^[a-fA-F0-9]{64}$') {
            throw 'Invalid Explorer++ package provenance. Prepare it from the official build download.'
        }
        $expectedNames = @('Explorer++.exe','License.txt','Readme.txt','explorerplusplus-package.json')
        $actualExplorerFiles = @(Get-ChildItem -LiteralPath $explorerPlusPlusPath -Force -ErrorAction Stop)
        if ($actualExplorerFiles.Count -ne $expectedNames.Count) { throw 'Unexpected Explorer++ package contents.' }
        foreach ($entry in $actualExplorerFiles) {
            if ($entry.PSIsContainer -or ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                    $entry.Name -cnotin $expectedNames) { throw "Unexpected Explorer++ package entry: $($entry.Name)" }
            if ($entry.Name -eq 'explorerplusplus-package.json') { continue }
            $record = $manifest.Files.PSObject.Properties[$entry.Name]
            if ($null -eq $record -or $record.Value -notmatch '^[a-fA-F0-9]{64}$' -or
                    (Get-FileHash -LiteralPath $entry.FullName -Algorithm SHA256).Hash -ne $record.Value) {
                throw "Explorer++ file does not match its recorded SHA-256: $($entry.Name)"
            }
        }
    }
    $payloadFiles = @(Get-ScoutBuildPayloadFiles `
            -LauncherPath $launcherPath `
            -RuntimeSourcePath $modulesPath -ChromiumRoot $chromiumPath -WlanRoot $wlanPath -ExplorerPlusPlusRoot $explorerPlusPlusPath)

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
                    IsRequired = $true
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
                IsRequired = $false
            })
    }

    $plannedComponentPaths = New-Object 'System.Collections.Generic.HashSet[string]' `
        ([StringComparer]::OrdinalIgnoreCase)
    foreach ($componentInput in $componentInputs) {
        $componentNumber++
        $resolvedComponentPath = Resolve-ScoutImagePath `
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
                Sha256     = Get-ScoutImageSha256 `
                    -LiteralPath $resolvedComponentPath
                IsProfileComponent = $componentInput.IsProfileComponent
                ProfileName = $componentInput.ProfileName
                PackageNamePattern = $componentInput.PackageNamePattern
                ExpectedArchitecture = $componentInput.ExpectedArchitecture
                ExpectedLanguage = $componentInput.ExpectedLanguage
                ExpectedVersionPrefix = $componentInput.ExpectedVersionPrefix
                IsRequired = $componentInput.IsRequired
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
    if ($IncludeWifi) {
        $sequence++
        $mutations.Add([pscustomobject]@{Sequence=$sequence;Action='VerifySignedNativeWlan'
            Source=$stagedWimPath;Target=$mountPath})
    }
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
    if ($chromiumPath) {
        $sequence++
        $mutations.Add([pscustomobject]@{Sequence=$sequence;Action='CopyChromiumPackage'
            Source=$chromiumPath;Target=(Join-Path $mountedPayloadPath 'tools/chromium')})
    }
    if ($IncludeWifi -and $wlanPath) { throw 'Native WinRE Wi-Fi cannot use a grafted WLAN package.' }
    if ($IncludeWifi) {
        $sequence++
        $mutations.Add([pscustomobject]@{Sequence=$sequence;Action='SuppressCopiedWinreShell'
            Source=$null;Target=(Join-Path $mountPath 'Windows/System32/winpeshl.ini')})
    }
    if ($wlanPath) {
        $sequence++
        $mutations.Add([pscustomobject]@{Sequence=$sequence;Action='CopyWlanPackage'
            Source=$wlanPath;Target=(Join-Path $mountedPayloadPath 'tools/wlan')})
        $sequence++
        $mutations.Add([pscustomobject]@{Sequence=$sequence;Action='StageOfflineWlanStack'
            Source=$wlanPath;Target=(Join-Path $mountPath 'Windows')})
    }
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
    $sequence++
    $mutations.Add([pscustomobject]@{
            Sequence = $sequence
            Action = if (Test-Path -LiteralPath $checksumPath) {
                'ReplaceChecksum'
            }
            else {
                'WriteChecksum'
            }
            Source = $outputWimPath
            Target = $checksumPath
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
            'The image index could not be validated because no compatible imaging provider is available. Execution must validate it before mounting.'
        )
    }
    if (Test-Path -LiteralPath $outputWimPath) {
        $warnings.Add('The planned WIM output already exists and would be replaced.')
    }
    if (Test-Path -LiteralPath $provenancePath) {
        $warnings.Add('The planned provenance manifest already exists and would be replaced.')
    }
    if (Test-Path -LiteralPath $checksumPath) {
        $warnings.Add('The planned checksum file already exists and would be replaced.')
    }
    if ($outputIsoPath -and (Test-Path -LiteralPath $outputIsoPath)) {
        $warnings.Add('The planned ISO output already exists and would be replaced.')
    }

    return [pscustomobject]@{
        SchemaId                = 'evac.build-plan'
        SchemaVersion           = '1.0'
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
        PayloadFiles            = $payloadFiles
        ChromiumRoot            = $chromiumPath
        ExplorerPlusPlusRoot    = $explorerPlusPlusPath
        WlanRoot                = $wlanPath
        IncludeWifi             = [bool]$IncludeWifi
        BuildIdentity           = $buildIdentity
        PayloadRelativePath     = $normalizedPayloadPath
        MountedPayloadPath      = $mountedPayloadPath
        StartnetPath            = $startnetPath
        RuntimeBuildIdentityPath = $runtimeBuildIdentityPath
        BuildProfile            = $BuildProfile
        OptionalComponents      = $optionalComponents.ToArray()
        WorkRoot                = $workPath
        StagedWim               = $stagedWimPath
        MountPath               = $mountPath
        OutputWim               = $outputWimPath
        ProvenancePath          = $provenancePath
        ChecksumPath            = $checksumPath
        PublicationStrategy     = 'AdjacentAtomicRename'
        OutputIso               = $outputIsoPath
        PlannedMutations        = $mutations.ToArray()
        Warnings                = $warnings.ToArray()
    }
}


function Get-LargeStreamHashBytes {
    # Hashes a stream with a 1 MiB buffer. HashAlgorithm.ComputeHash(Stream) reads
    # 4 KiB at a time on .NET Framework, which is 2-3x slower on multi-GB images.
    param(
        [Parameter(Mandatory)][System.IO.Stream]$Stream,
        [Parameter(Mandatory)][System.Security.Cryptography.HashAlgorithm]$Algorithm
    )
    $buffer = New-Object byte[] (1MB)
    while (($count = $Stream.Read($buffer, 0, $buffer.Length)) -gt 0) {
        [void]$Algorithm.TransformBlock($buffer, 0, $count, $null, 0)
    }
    [void]$Algorithm.TransformFinalBlock($buffer, 0, 0)
    return $Algorithm.Hash
}

Export-ModuleMember -Function @(
    'Assert-ScoutBuildProfileImage'
    'Import-ScoutWinPEBuildProfile'
    'New-ScoutImageBuildPlan'
)
