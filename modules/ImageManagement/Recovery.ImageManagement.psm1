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

        [string]$OutputIso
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

    $comparison = [StringComparison]::OrdinalIgnoreCase
    foreach ($generatedPath in @(
            $workPath
            $stagingPath
            $mountPath
            $stagedWimPath
            $outputWimPath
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
    if ($outputIsoPath -and
            (Test-RecoveryImagePathWithin `
                -Path $outputIsoPath `
                -Directory $mountPath)) {
        throw "The output ISO must not be located beneath the mount path: $mountPath"
    }

    $generatedFiles = @($stagedWimPath, $outputWimPath, $outputIsoPath) |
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

    $mutations = New-Object System.Collections.Generic.List[object]
    $mutations.Add([pscustomobject]@{
            Sequence = 1
            Action   = 'CreateWorkingDirectories'
            Source   = $null
            Target   = $workPath
        })
    $mutations.Add([pscustomobject]@{
            Sequence = 2
            Action   = 'CopySourceWim'
            Source   = $sourcePath
            Target   = $stagedWimPath
        })
    $mutations.Add([pscustomobject]@{
            Sequence = 3
            Action   = 'MountStagedWim'
            Source   = $stagedWimPath
            Target   = $mountPath
        })
    $mutations.Add([pscustomobject]@{
            Sequence = 4
            Action   = 'CopyPlatformPayload'
            Source   = $platformPath
            Target   = $mountPath
        })
    $mutations.Add([pscustomobject]@{
            Sequence = 5
            Action   = 'ConfigureWinPEStartup'
            Source   = $launcherPath
            Target   = $mountPath
        })
    $mutations.Add([pscustomobject]@{
            Sequence = 6
            Action   = 'CommitAndUnmountStagedWim'
            Source   = $mountPath
            Target   = $stagedWimPath
        })
    $mutations.Add([pscustomobject]@{
            Sequence = 7
            Action   = if (Test-Path -LiteralPath $outputWimPath) {
                'ReplaceOutputWim'
            }
            else {
                'WriteOutputWim'
            }
            Source   = $stagedWimPath
            Target   = $outputWimPath
        })

    if ($IncludeIso) {
        $mutations.Add([pscustomobject]@{
                Sequence = 8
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
        WorkRoot                = $workPath
        StagedWim               = $stagedWimPath
        MountPath               = $mountPath
        OutputWim               = $outputWimPath
        OutputIso               = $outputIsoPath
        PlannedMutations        = $mutations.ToArray()
        Warnings                = $warnings.ToArray()
    }
}


Export-ModuleMember -Function @(
    'Get-RecoveryWimMetadata'
    'New-RecoveryImageBuildPlan'
)
