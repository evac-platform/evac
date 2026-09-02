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
    Explicit paths to locally supplied WinPE optional-component CAB files.
    Components are hashed for provenance and are never downloaded.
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

        [string[]]$OptionalComponentPath = @()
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
    foreach ($componentPath in $OptionalComponentPath) {
        $componentNumber++
        $resolvedComponentPath = Resolve-RecoveryImagePath `
            -Path $componentPath `
            -BasePath $platformPath
        if ([System.IO.Path]::GetExtension($resolvedComponentPath) -ine '.cab') {
            throw "Optional component must be a CAB file: $resolvedComponentPath"
        }
        if (-not (Test-Path -LiteralPath $resolvedComponentPath -PathType Leaf)) {
            throw "Optional component was not found: $resolvedComponentPath"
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
    'Get-RecoveryWimMetadata'
    'New-RecoveryImageBuildPlan'
)
