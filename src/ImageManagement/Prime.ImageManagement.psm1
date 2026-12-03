#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) `
        'Core/Time/Prime.Time.psd1') -ErrorAction Stop

$imagingModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Imaging/Engine/Prime.Imaging.psd1'
Import-Module $imagingModule -ErrorAction Stop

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

function Get-PrimeWimMetadata {
    <#
    .SYNOPSIS
    Returns file provenance and provider-neutral index metadata for a WIM.

    .DESCRIPTION
    Reads and optionally hashes an explicitly selected WIM without mounting or
    changing it. Index inspection is delegated to the Imaging Engine.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$ImagePath,

        [switch]$SkipHash
    )

    $resolvedPath = Resolve-ScoutImagePath -Path $ImagePath
    if ([System.IO.Path]::GetExtension($resolvedPath) -ine '.wim') {
        throw "Image path must identify a WIM file: $resolvedPath"
    }
    if (-not (Test-Path -LiteralPath $resolvedPath -PathType Leaf)) {
        throw "WIM file was not found: $resolvedPath"
    }

    $file = Get-Item -LiteralPath $resolvedPath -ErrorAction Stop
    $inspection = Invoke-PrimeImagingOperation `
        -OperationType InspectWim `
        -Parameters @{ ImagePath = $resolvedPath }
    $metadataAvailable = $inspection.Status -eq 'Succeeded'
    $inspectionData = if ($metadataAvailable) { $inspection.Data } else { $null }
    $images = @()
    $inspectionErrors = @()
    if ($metadataAvailable) {
        $images = @($inspectionData.Images)
    }
    else {
        $inspectionErrors = @($inspection.Errors)
    }
    $sha256 = if ($SkipHash) {
        $null
    }
    else {
        Get-ScoutImageSha256 -LiteralPath $resolvedPath
    }

    return [pscustomobject][ordered]@{
        InspectedAtUtc = Get-PrimeUtcNow
        Path = $resolvedPath
        SizeBytes = [UInt64]$file.Length
        LastWriteTimeUtc = $file.LastWriteTimeUtc
        Sha256 = $sha256
        MetadataProvider = if ($metadataAvailable) {
            $inspection.ProviderId
        }
        else {
            $null
        }
        MetadataAvailable = $metadataAvailable
        Images = $images
        InspectionErrors = $inspectionErrors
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
    'Get-PrimeWimMetadata'
)
