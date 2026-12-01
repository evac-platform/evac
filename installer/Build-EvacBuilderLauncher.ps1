#Requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$OutputDirectory,
    [ValidatePattern('^\d+\.\d+\.\d+$')][string]$Version
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
if (-not $Version) {
    Import-Module (Join-Path $root 'build/Scout.BuilderModel.psm1') -Force
    $Version = Get-ScoutBuilderVersion -PlatformRoot $root
}
$compiler = Join-Path ([Environment]::GetFolderPath('Windows')) 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
if (-not (Test-Path -LiteralPath $compiler -PathType Leaf)) { throw 'The Windows .NET Framework compiler is required.' }
[void][IO.Directory]::CreateDirectory($OutputDirectory)
$output = Join-Path $OutputDirectory 'EVAC-Builder.exe'
$scratch = Join-Path $root 'work/builder-launcher-compile'
[void][IO.Directory]::CreateDirectory($scratch)
$metadata = Join-Path $scratch ([guid]::NewGuid().ToString('N') + '.cs')
[IO.File]::WriteAllText($metadata, ('[assembly:System.Reflection.AssemblyTitle("EVAC Builder")][assembly:System.Reflection.AssemblyProduct("EVAC Builder")][assembly:System.Reflection.AssemblyVersion("' + $Version + '.0")][assembly:System.Reflection.AssemblyFileVersion("' + $Version + '.0")]'))
try {
    & $compiler /nologo /target:winexe /platform:x64 /reference:System.Windows.Forms.dll `
        ("/win32manifest:" + (Join-Path $PSScriptRoot 'BuilderLauncher.manifest')) `
        ("/out:$output") $metadata (Join-Path $PSScriptRoot 'BuilderLauncher.cs')
    if ($LASTEXITCODE -ne 0) { throw 'Builder launcher compilation failed.' }
}
finally { Remove-Item -LiteralPath $metadata -ErrorAction SilentlyContinue }
[pscustomobject]@{ Launcher = $output; Version = $Version; Sha256 = (Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash.ToLowerInvariant() }
