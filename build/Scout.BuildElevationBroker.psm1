#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

<#
This module is the build layer's only dependency on the EVAC Scout
elevation broker (see ../broker/README.md). It wraps the broker's unelevated
client script and turns its raw `dism.exe` text output into the same shape
that native `Get-WindowsImage`/`Get-WindowsPackage` cmdlets already return,
so the rest of build/*.psm1 does not need to know which path serviced a call.
#>

$script:ScoutElevationBrokerClientPath =
    'C:\ProgramData\EvacScoutElevation\Client\Invoke-ElevatedScout.ps1'


function Get-ScoutElevationBrokerClientPath {
    <#
    .SYNOPSIS
    Resolves the installed broker client path, honoring a test/operator override.
    #>
    [CmdletBinding()]
    param()

    $override = [Environment]::GetEnvironmentVariable(
        'EVAC_ELEVATION_BROKER_CLIENT'
    )
    if (-not [string]::IsNullOrWhiteSpace($override)) {
        return $override
    }
    return $script:ScoutElevationBrokerClientPath
}


function Test-ScoutElevationBrokerAvailable {
    <#
    .SYNOPSIS
    Returns whether the broker client is installed on this host.
    #>
    [CmdletBinding()]
    param()

    return [System.IO.File]::Exists((Get-ScoutElevationBrokerClientPath))
}


function Invoke-ScoutElevationBrokerOperation {
    <#
    .SYNOPSIS
    Submits one allowlisted operation to the installed broker and returns its result.

    .DESCRIPTION
    Thin pass-through to broker/Client/Invoke-ElevatedScout.ps1. Throws with the
    broker's own error message (which includes the full DISM output) on failure.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateSet(
            'Mount-Wim',
            'Dismount-Wim-Save',
            'Dismount-Wim-Discard',
            'Cleanup-Wim',
            'Get-MountedWim',
            'Get-WimInfo',
            'Get-Packages',
            'Add-Package',
            'Get-PackageInfo',
            'Set-ScoutStartnet',
            'Prepare-WinreWifiSource'
        )]
        [string]$Operation,

        [string]$ImagePath,

        [string]$MountPath,

        [switch]$SuppressWinreShell,

        [string[]]$PackagePath,

        [int]$Index,

        [ValidateRange(5, 14400)]
        [int]$TimeoutSeconds = 7200
    )

    $clientPath = Get-ScoutElevationBrokerClientPath
    if (-not (Test-Path -LiteralPath $clientPath -PathType Leaf)) {
        throw "The Scout elevation broker client was not found: $clientPath. Install it once with broker/Install-EvacScoutElevationBroker.ps1 (see broker/README.md)."
    }

    $brokerParameters = @{
        Operation = $Operation
        TimeoutSeconds = $TimeoutSeconds
    }
    if ($PSBoundParameters.ContainsKey('ImagePath')) {
        $brokerParameters['ImagePath'] = $ImagePath
    }
    if ($PSBoundParameters.ContainsKey('MountPath')) {
        $brokerParameters['MountPath'] = $MountPath
    }
    if ($PSBoundParameters.ContainsKey('PackagePath')) {
        $brokerParameters['PackagePath'] = $PackagePath
    }
    if ($PSBoundParameters.ContainsKey('Index')) {
        $brokerParameters['Index'] = $Index
    }

    if ($SuppressWinreShell) { $brokerParameters.SuppressWinreShell = $true }
    return & $clientPath @brokerParameters
}


function ConvertFrom-ScoutDismPackageTable {
    <#
    .SYNOPSIS
    Parses `dism /Get-Packages /Format:Table` output into PackageName/PackageState rows.
    #>
    [CmdletBinding()]
    param (
        [AllowEmptyCollection()]
        [string[]]$DismOutput = @()
    )

    $packages = New-Object 'System.Collections.Generic.List[object]'
    foreach ($line in $DismOutput) {
        if ($line -notmatch '\|') {
            continue
        }
        $columns = @($line -split '\|' | ForEach-Object { $_.Trim() })
        if ($columns.Count -lt 2 -or [string]::IsNullOrWhiteSpace($columns[0])) {
            continue
        }
        if ($columns[0] -eq 'Package Identity' -or $columns[0] -match '^-+$') {
            continue
        }
        $packages.Add([pscustomobject]@{
                PackageName = $columns[0]
                PackageState = $columns[1]
            })
    }
    return $packages.ToArray()
}


function ConvertFrom-ScoutDismPackageInfo {
    <#
    .SYNOPSIS
    Parses `dism /Online /Get-PackageInfo` output for the package identity line.
    #>
    [CmdletBinding()]
    param (
        [AllowEmptyCollection()]
        [string[]]$DismOutput = @()
    )

    foreach ($line in $DismOutput) {
        if ($line -match '^\s*Package Identity\s*:\s*(?<value>.+?)\s*$') {
            return [pscustomobject]@{ PackageName = $Matches['value'] }
        }
    }
    throw 'DISM package-info output did not contain a Package Identity line.'
}


function ConvertFrom-ScoutDismMountedImageList {
    <#
    .SYNOPSIS
    Parses `dism /Get-MountedImageInfo` output into one row per mounted image.
    #>
    [CmdletBinding()]
    param (
        [AllowEmptyCollection()]
        [string[]]$DismOutput = @()
    )

    $records = New-Object 'System.Collections.Generic.List[object]'
    $current = $null
    foreach ($line in $DismOutput) {
        if ($line -match '^\s*Mount Dir\s*:\s*(?<value>.+?)\s*$') {
            if ($null -ne $current) {
                $records.Add([pscustomobject]$current)
            }
            $current = [ordered]@{
                Path = $Matches['value']
                Status = $null
                MountedReadWrite = $null
            }
            continue
        }
        if ($null -eq $current) {
            continue
        }
        if ($line -match '^\s*Status\s*:\s*(?<value>.+?)\s*$') {
            $current.Status = $Matches['value']
        }
        elseif ($line -match '^\s*Mounted Read/Write\s*:\s*(?<value>.+?)\s*$') {
            $current.MountedReadWrite = $Matches['value']
        }
    }
    if ($null -ne $current) {
        $records.Add([pscustomobject]$current)
    }
    return $records.ToArray()
}


function ConvertFrom-ScoutDismWimInfoSummary {
    <#
    .SYNOPSIS
    Parses `dism /Get-WimInfo /WimFile:X` output into one row per image index.
    #>
    [CmdletBinding()]
    param (
        [AllowEmptyCollection()]
        [string[]]$DismOutput = @()
    )

    $images = New-Object 'System.Collections.Generic.List[object]'
    $current = $null
    foreach ($line in $DismOutput) {
        if ($line -match '^\s*Index\s*:\s*(?<value>\d+)\s*$') {
            if ($null -ne $current) {
                $images.Add([pscustomobject]$current)
            }
            $current = [ordered]@{
                ImageIndex = [int]$Matches['value']
                ImageName = $null
                ImageDescription = $null
            }
            continue
        }
        if ($null -eq $current) {
            continue
        }
        if ($line -match '^\s*Name\s*:\s*(?<value>.*?)\s*$') {
            $current.ImageName = $Matches['value']
        }
        elseif ($line -match '^\s*Description\s*:\s*(?<value>.*?)\s*$') {
            $current.ImageDescription = $Matches['value']
        }
    }
    if ($null -ne $current) {
        $images.Add([pscustomobject]$current)
    }
    return $images.ToArray()
}


function ConvertFrom-ScoutDismWimInfoDetail {
    <#
    .SYNOPSIS
    Parses `dism /Get-WimInfo /WimFile:X /Index:N` output for one image's
    architecture, version, and language detail.

    .DESCRIPTION
    Throws if Architecture or Version is absent, so a build fails closed on an
    unrecognized DISM output shape rather than silently accepting an
    unverified image. Languages is best-effort: an empty result only skips
    the (already optional) language check in Assert-ScoutBuildProfileImage.
    #>
    [CmdletBinding()]
    param (
        [AllowEmptyCollection()]
        [string[]]$DismOutput = @()
    )

    $architecture = $null
    $version = $null
    $languages = New-Object 'System.Collections.Generic.List[string]'
    $inLanguages = $false
    foreach ($line in $DismOutput) {
        if ($line -match '^\s*Architecture\s*:\s*(?<value>\S+)\s*$') {
            $architecture = $Matches['value']
            $inLanguages = $false
            continue
        }
        if ($line -match '^\s*Version\s*:\s*(?<value>\S+)\s*$') {
            $version = $Matches['value']
            $inLanguages = $false
            continue
        }
        if ($line -match '^\s*Languages\s*:\s*$') {
            $inLanguages = $true
            continue
        }
        if ($inLanguages) {
            if ($line -match '^\s*(?<value>[a-zA-Z]{2,3}(?:-[a-zA-Z]{2,4})?)\s*(?:\(Default\))?\s*$') {
                $languages.Add($Matches['value'])
                continue
            }
            $inLanguages = $false
        }
        if ($line -match '^\s*[A-Za-z][A-Za-z /]*\s*:\s*') {
            $inLanguages = $false
        }
    }

    if ([string]::IsNullOrWhiteSpace($architecture)) {
        throw 'DISM per-index Get-WimInfo output did not contain an Architecture line.'
    }
    if ([string]::IsNullOrWhiteSpace($version)) {
        throw 'DISM per-index Get-WimInfo output did not contain a Version line.'
    }

    return [pscustomobject]@{
        Architecture = $architecture
        Version = $version
        Languages = $languages.ToArray()
    }
}


function Get-ScoutBrokerWimMetadata {
    <#
    .SYNOPSIS
    Broker-backed equivalent of Prime.ImageManagement's Get-PrimeWimMetadata.

    .DESCRIPTION
    Produces the same shape (Path, SizeBytes, Sha256, MetadataAvailable,
    Images[ImageIndex/ImageName/ImageDescription/Architecture/Version/Languages])
    for the fields the build layer actually consumes, using two read-only
    broker Get-WimInfo calls (an index summary, then one per-index detail
    call) instead of an elevated Get-WindowsImage.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$ImagePath,

        [switch]$SkipHash
    )

    $resolvedPath = [System.IO.Path]::GetFullPath($ImagePath)
    if (-not (Test-Path -LiteralPath $resolvedPath -PathType Leaf)) {
        throw "WIM file was not found: $resolvedPath"
    }
    $file = Get-Item -LiteralPath $resolvedPath -ErrorAction Stop

    # Mirrors Get-PrimeWimMetadata's contract: inspection failure (broker
    # unavailable, path outside its allowlist, or a file DISM cannot read) is
    # reported through MetadataAvailable/InspectionErrors, not a thrown error.
    $images = New-Object 'System.Collections.Generic.List[object]'
    $inspectionErrors = New-Object 'System.Collections.Generic.List[object]'
    $metadataAvailable = $false
    try {
        $summaryResult = Invoke-ScoutElevationBrokerOperation `
            -Operation 'Get-WimInfo' `
            -ImagePath $resolvedPath `
            -TimeoutSeconds 300
        $summaryImages = @(ConvertFrom-ScoutDismWimInfoSummary -DismOutput @($summaryResult.Output))

        foreach ($summaryImage in $summaryImages) {
            $detailResult = Invoke-ScoutElevationBrokerOperation `
                -Operation 'Get-WimInfo' `
                -ImagePath $resolvedPath `
                -Index $summaryImage.ImageIndex `
                -TimeoutSeconds 300
            $detail = ConvertFrom-ScoutDismWimInfoDetail -DismOutput @($detailResult.Output)
            $images.Add([pscustomobject][ordered]@{
                    ImageIndex = $summaryImage.ImageIndex
                    ImageName = $summaryImage.ImageName
                    ImageDescription = $summaryImage.ImageDescription
                    Architecture = $detail.Architecture
                    Version = $detail.Version
                    Languages = $detail.Languages
                })
        }
        $metadataAvailable = $true
    }
    catch {
        $images.Clear()
        $inspectionErrors.Add([pscustomobject]@{
                TechnicalDetails = $_.Exception.Message
            })
    }

    $sha256 = if ($SkipHash) {
        $null
    }
    else {
        $stream = $null
        $algorithm = $null
        try {
            $stream = [System.IO.FileStream]::new($resolvedPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read, 1048576, [System.IO.FileOptions]::SequentialScan)
            $algorithm = [System.Security.Cryptography.SHA256]::Create()
            ([BitConverter]::ToString((Get-LargeStreamHashBytes -Stream $stream -Algorithm $algorithm))).Replace('-', '').ToLowerInvariant()
        }
        finally {
            if ($algorithm) { $algorithm.Dispose() }
            if ($stream) { $stream.Dispose() }
        }
    }

    return [pscustomobject][ordered]@{
        Path = $resolvedPath
        SizeBytes = [UInt64]$file.Length
        LastWriteTimeUtc = $file.LastWriteTimeUtc
        Sha256 = $sha256
        MetadataProvider = if ($metadataAvailable) { 'winpe-elevation-broker' } else { $null }
        MetadataAvailable = $metadataAvailable
        Images = $images.ToArray()
        InspectionErrors = $inspectionErrors.ToArray()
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
    'Get-ScoutElevationBrokerClientPath'
    'Test-ScoutElevationBrokerAvailable'
    'Invoke-ScoutElevationBrokerOperation'
    'ConvertFrom-ScoutDismPackageTable'
    'ConvertFrom-ScoutDismPackageInfo'
    'ConvertFrom-ScoutDismMountedImageList'
    'ConvertFrom-ScoutDismWimInfoSummary'
    'ConvertFrom-ScoutDismWimInfoDetail'
    'Get-ScoutBrokerWimMetadata'
)
