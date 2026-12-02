#Requires -Version 5.1
<#
.SYNOPSIS
Prebuilds the platform's C# helpers into DLLs inside a staged runtime src tree.

.DESCRIPTION
Run under Windows PowerShell 5.1 so the DLLs target the same .NET Framework the
recovery environment uses. For every entry in src/Core/Native/Prime.Native.psm1 (catalog)
this compiles the listed sources into <Directory>/native/Prime.Native.<Name>.dll
and writes a manifest with the SHA-256 of each source file and of the DLL. The
runtime loader refuses any DLL whose manifest does not match, then falls back to
compiling the sources in memory. Output stays in the staged image and is never
committed. This script does not touch disks or the host.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SrcRoot,
    # Staged launcher folder; when given, its console helper is prebuilt as well.
    [string]$LauncherRoot
)

$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -eq 'Core') {
    throw 'Native assemblies must be prebuilt with Windows PowerShell 5.1 (Add-Type -OutputAssembly).'
}
$SrcRoot = (Resolve-Path -LiteralPath $SrcRoot).Path
Import-Module (Join-Path $SrcRoot 'Core/Native/Prime.Native.psd1') -Force -ErrorAction Stop

function Get-FileSha256Lower([string]$Path) {
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

foreach ($spec in @(Get-PrimeNativeAssemblySpec)) {
    $sourceDirectory = Join-Path $SrcRoot $spec.Directory
    $sources = @($spec.Sources | ForEach-Object { Join-Path $sourceDirectory $_ })
    foreach ($source in $sources) {
        if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "Native source is missing: $source" }
    }
    $dllPath = Get-PrimeNativeAssemblyPath -Spec $spec -SrcRoot $SrcRoot
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dllPath))
    foreach ($stale in @($dllPath, ($dllPath + '.manifest'))) {
        if (Test-Path -LiteralPath $stale) { Remove-Item -LiteralPath $stale -Force }
    }
    $arguments = @{ Path = $sources; OutputAssembly = $dllPath; OutputType = 'Library'; ErrorAction = 'Stop' }
    if (@($spec.ReferencedAssemblies).Count -gt 0) { $arguments.ReferencedAssemblies = @($spec.ReferencedAssemblies) }
    Add-Type @arguments
    if (-not (Test-Path -LiteralPath $dllPath -PathType Leaf)) { throw "Compilation produced no DLL for $($spec.Name)." }
    $manifestLines = @("evac-native 1 $($spec.Name)", "assembly $(Get-FileSha256Lower $dllPath)") +
        @($spec.Sources | ForEach-Object { "source $(Get-FileSha256Lower (Join-Path $sourceDirectory $_)) $_" })
    [IO.File]::WriteAllText(($dllPath + '.manifest'), (($manifestLines -join "`n") + "`n"), (New-Object Text.UTF8Encoding($false)))
    Write-Host ("[INFO] Prebuilt native assembly {0} ({1} KB)." -f $spec.Name, [int]((Get-Item -LiteralPath $dllPath).Length / 1KB))
}

if ($LauncherRoot) {
    # The launcher cannot import platform modules before it starts, so it has its
    # own manifest name and verifier (launcher/ConsoleHost.ps1).
    $LauncherRoot = (Resolve-Path -LiteralPath $LauncherRoot).Path
    $source = Join-Path $LauncherRoot 'ConsoleNativeMethods.cs'
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "Launcher native source is missing: $source" }
    $dllPath = Join-Path (Join-Path $LauncherRoot 'native') 'Prime.Launcher.Console.dll'
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dllPath))
    foreach ($stale in @($dllPath, ($dllPath + '.manifest'))) {
        if (Test-Path -LiteralPath $stale) { Remove-Item -LiteralPath $stale -Force }
    }
    Add-Type -Path $source -OutputAssembly $dllPath -OutputType Library -ErrorAction Stop
    if (-not (Test-Path -LiteralPath $dllPath -PathType Leaf)) { throw 'Compilation produced no launcher DLL.' }
    $manifestLines = @('evac-native 1 LauncherConsole', "assembly $(Get-FileSha256Lower $dllPath)",
        "source $(Get-FileSha256Lower $source) ConsoleNativeMethods.cs")
    [IO.File]::WriteAllText(($dllPath + '.manifest'), (($manifestLines -join "`n") + "`n"), (New-Object Text.UTF8Encoding($false)))
    Write-Host ("[INFO] Prebuilt launcher console assembly ({0} KB)." -f [int]((Get-Item -LiteralPath $dllPath).Length / 1KB))
}
