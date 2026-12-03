#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Loads the platform's C# helpers. A DLL prebuilt at image-build time is used
# only when its manifest proves it was compiled from byte-identical sources and
# the DLL itself is unchanged; any doubt falls back to compiling the shipped
# sources in memory, which is the original behaviour. Nothing here touches disks.

$script:SrcRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)

# Native C# helpers that can be prebuilt into a DLL when the recovery image is
# assembled. Each entry lists the exact source files, compiled together.
# Directory is relative to the runtime src root.
$script:Catalog = @(
    @{ Name = 'VhdxCapture'; Directory = 'Capture'
       Sources = @('VhdxNative.cs', 'VhdxNtfsAllocation.cs', 'VhdxSparseWriter.cs')
       ProbeType = 'Prime.Vhdx.CloneJob'; ReferencedAssemblies = @() }
    # System.Xml is needed by .NET Framework (Windows PowerShell 5.1) only.
    @{ Name = 'Macrium'; Directory = 'Restore'; Sources = @('MacriumImage.cs')
       ProbeType = 'Prime.Macrium.MrimgImage'; ReferencedAssemblies = @('System.Xml') }
    @{ Name = 'VhdxRestore'; Directory = 'Restore'; Sources = @('VhdxRestoreNative.cs')
       ProbeType = 'Prime.VhdxRestore.Image'; ReferencedAssemblies = @() }
    @{ Name = 'VolumeFlags'; Directory = 'Storage'; Sources = @('NativeVolumeFlags.cs')
       ProbeType = 'Prime.NativeVolumeFlags'; ReferencedAssemblies = @() }
    @{ Name = 'GptLayout'; Directory = 'Storage'; Sources = @('GptLayoutReader.cs')
       ProbeType = 'Prime.GptLayoutReaderV1'; ReferencedAssemblies = @() }
    @{ Name = 'ImageReadLease'; Directory = 'Restore'; Sources = @('RestoreImageReadLease.cs')
       ProbeType = 'Prime.Restore.ImageReadLease'; ReferencedAssemblies = @() }
)

function Get-PrimeNativeAssemblySpec {
    [CmdletBinding()]
    param([string]$Name)
    if (-not $PSBoundParameters.ContainsKey('Name')) { return $script:Catalog }
    foreach ($spec in $script:Catalog) { if ($spec.Name -ceq $Name) { return $spec } }
    throw "Unknown native assembly '$Name'."
}

function Get-PrimeNativeAssemblyPath {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Spec, [string]$SrcRoot = $script:SrcRoot)
    Join-Path (Join-Path (Join-Path $SrcRoot $Spec.Directory) 'native') ("Prime.Native.$($Spec.Name).dll")
}

function Get-PrimeNativeBytesSha256 {
    param([byte[]]$Bytes)
    $algorithm = [Security.Cryptography.SHA256]::Create()
    try { ([BitConverter]::ToString($algorithm.ComputeHash($Bytes))).Replace('-', '').ToLowerInvariant() }
    finally { $algorithm.Dispose() }
}

function Import-PrimeVerifiedNativeAssembly {
    # Returns $true only when a verified prebuilt assembly was loaded.
    param([object]$Spec, [string]$SrcRoot)
    try {
        $dllPath = Get-PrimeNativeAssemblyPath -Spec $Spec -SrcRoot $SrcRoot
        $manifestPath = $dllPath + '.manifest'
        if (-not ([IO.File]::Exists($dllPath) -and [IO.File]::Exists($manifestPath))) { return $false }
        # Text manifest (no JSON parsing, which is slow on a cold PowerShell 5.1):
        #   evac-native 1 <Name> / assembly <sha256> / source <sha256> <file name>
        $lines = [IO.File]::ReadAllLines($manifestPath)
        if ($lines.Count -lt 3 -or $lines[0] -cne "evac-native 1 $($Spec.Name)") { return $false }
        $assemblySha256 = $null
        $recorded = @{}
        foreach ($line in $lines[1..($lines.Count - 1)]) {
            $parts = $line.Split(' ', 3)
            if ($parts[0] -ceq 'assembly' -and $parts.Count -eq 2) { $assemblySha256 = $parts[1] }
            elseif ($parts[0] -ceq 'source' -and $parts.Count -eq 3) { $recorded[$parts[2]] = $parts[1] }
            else { return $false }
        }
        if ($recorded.Count -ne @($Spec.Sources).Count) { return $false }
        $sourceDirectory = Join-Path $SrcRoot $Spec.Directory
        foreach ($name in @($Spec.Sources)) {
            if (-not $recorded.ContainsKey($name)) { return $false }
            $bytes = [IO.File]::ReadAllBytes((Join-Path $sourceDirectory $name))
            if ((Get-PrimeNativeBytesSha256 -Bytes $bytes) -cne $recorded[$name]) { return $false }
        }
        # Hash and load the same in-memory bytes so the file cannot change between.
        $dllBytes = [IO.File]::ReadAllBytes($dllPath)
        if ((Get-PrimeNativeBytesSha256 -Bytes $dllBytes) -cne $assemblySha256) { return $false }
        [void][Reflection.Assembly]::Load($dllBytes)
        return $null -ne ($Spec.ProbeType -as [type])
    } catch { return $false }
}

function Initialize-PrimeNativeAssembly {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Name, [string]$SrcRoot = $script:SrcRoot)
    $spec = Get-PrimeNativeAssemblySpec -Name $Name
    if ($null -ne ($spec.ProbeType -as [type])) { return }
    if (Import-PrimeVerifiedNativeAssembly -Spec $spec -SrcRoot $SrcRoot) { return }
    $sources = @($spec.Sources | ForEach-Object { Join-Path (Join-Path $SrcRoot $spec.Directory) $_ })
    $references = @($spec.ReferencedAssemblies)
    # On PowerShell 7 naming references would replace the default set.
    if ($references.Count -gt 0 -and $PSVersionTable.PSEdition -ne 'Core') {
        Add-Type -Path $sources -ReferencedAssemblies $references -ErrorAction Stop
    } else {
        Add-Type -Path $sources -ErrorAction Stop
    }
}

Export-ModuleMember -Function Initialize-PrimeNativeAssembly, Get-PrimeNativeAssemblySpec, Get-PrimeNativeAssemblyPath
