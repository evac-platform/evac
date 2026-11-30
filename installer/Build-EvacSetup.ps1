#Requires -Version 5.1
[CmdletBinding()]
param([string]$MsiPath, [string]$OutputDirectory)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
# The Builder has its own version, independent of Platform.Version (Scout).
Import-Module (Join-Path $root 'build\Scout.BuilderModel.psm1') -Force
$version=Get-ScoutBuilderVersion -PlatformRoot $root
if(-not $OutputDirectory){$OutputDirectory=Join-Path $root 'dist'}
if(-not $MsiPath){$MsiPath=Join-Path $OutputDirectory "EVAC-Builder-$version-x64.msi"}
if(@(git -C $root status --porcelain --untracked-files=no).Count -gt 0){throw 'Commit tracked changes before building the public setup.'}
if(-not(Test-Path -LiteralPath $MsiPath)){throw 'Build the MSI first.'}
$stage=Join-Path $root ('work\setup-staging\'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($stage)
foreach($name in @('Start-EvacSetup.ps1','Invoke-EvacSetup.ps1','Setup.Engine.psm1')){Copy-Item (Join-Path $PSScriptRoot $name) $stage}
foreach($name in @('Scout.BuilderModel.psm1','Scout.AdkSetup.psm1','Invoke-ScoutAdkSetup.ps1')){Copy-Item (Join-Path $root ('build\'+$name)) $stage}
Copy-Item -LiteralPath $MsiPath -Destination $stage
Copy-Item (Join-Path $root 'LICENSE') $stage
[IO.File]::WriteAllText((Join-Path $stage 'version.txt'),$version)
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip=$stage+'.zip'
[IO.Compression.ZipFile]::CreateFromDirectory($stage,$zip,[IO.Compression.CompressionLevel]::NoCompression,$false)
$compiler=Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$output=Join-Path $OutputDirectory "EVAC-Builder-Setup-$version-x64.exe"
$versionSource=$zip+'.cs'
[IO.File]::WriteAllText($versionSource,('[assembly:System.Reflection.AssemblyVersion("'+$version+'.0")][assembly:System.Reflection.AssemblyFileVersion("'+$version+'.0")]'))
& $compiler /nologo /target:winexe /platform:x64 /reference:System.Windows.Forms.dll /reference:System.IO.Compression.dll /reference:System.IO.Compression.FileSystem.dll ("/win32manifest:"+(Join-Path $PSScriptRoot 'SetupLauncher.manifest')) ("/resource:$zip,SetupPayload") ("/out:$output") $versionSource (Join-Path $PSScriptRoot 'SetupLauncher.cs')
if($LASTEXITCODE -ne 0){throw 'Setup launcher compilation failed.'}
$hash=(Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash.ToLowerInvariant()
[IO.File]::WriteAllText(($output+'.sha256'),($hash+'  '+[IO.Path]::GetFileName($output)+"`n"),(New-Object Text.UTF8Encoding($false)))
[pscustomobject]@{Setup=$output;Version=$version;Sha256=$hash;SourceCommit=(& git -C $root rev-parse HEAD);MsiSha256=(Get-FileHash $MsiPath).Hash.ToLowerInvariant()}
