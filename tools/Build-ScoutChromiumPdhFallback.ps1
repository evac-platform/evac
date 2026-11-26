#Requires -Version 5.1
<# Builds only the project's unavailable-counter adapter. Does not download tooling. #>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ZigPath,
    [Parameter(Mandatory)][string]$Destination
)
$ErrorActionPreference='Stop'
if([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT){throw 'The pinned adapter compiler requires a Windows host.'}
$repo=Split-Path -Parent $PSScriptRoot
$source=Join-Path $repo 'src/Browser/Compatibility/pdh_unavailable.c'
$profile=Get-Content (Join-Path $repo 'src/Browser/Compatibility/pdh-profile.json') -Raw | ConvertFrom-Json
$destinationPath=[IO.Path]::GetFullPath($Destination).TrimEnd('\','/')
if(Test-Path -LiteralPath $destinationPath){throw 'Fallback destination already exists; select a new directory.'}
if((Get-FileHash -LiteralPath $ZigPath).Hash -ine $profile.CompilerSha256){throw 'Zig compiler hash does not match the reviewed release.'}
if((Get-FileHash -LiteralPath $source).Hash -ine $profile.SourceSha256){throw 'Adapter source does not match the reviewed profile.'}
if((Get-FileHash -LiteralPath (Join-Path $repo 'LICENSE')).Hash -ine $profile.LicenseSha256){throw 'Adapter license does not match the reviewed profile.'}
$cursor=Split-Path -Parent $destinationPath
while($cursor){
    if(Test-Path -LiteralPath $cursor){
        if(((Get-Item -LiteralPath $cursor -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw 'Fallback destination must not traverse reparse points.'}
    }
    $parent=Split-Path -Parent $cursor;if($parent -eq $cursor){break};$cursor=$parent
}
$repoPath=[IO.Path]::GetFullPath($repo).TrimEnd('\','/')
if($destinationPath.StartsWith($repoPath+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase) -and
        -not $destinationPath.StartsWith((Join-Path $repoPath 'work')+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase) -and
        -not $destinationPath.StartsWith((Join-Path $repoPath 'dist')+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase)){
    throw 'Generated fallback files inside the repository must remain under ignored work/ or dist/.'
}
[void][IO.Directory]::CreateDirectory($destinationPath)
$binary=Join-Path $destinationPath 'pdh.dll'
$process=Start-Process -FilePath $ZigPath -WindowStyle Hidden -Wait -PassThru -ErrorAction Stop `
    -ArgumentList @('cc','-target','x86_64-windows-gnu','-shared','-nostdlib','-fno-stack-protector','-ffreestanding','-Os',
        '-Wl,--entry,DllMain','-Wl,--subsystem,windows',('"'+$source+'"'),'-o',('"'+$binary+'"')) `
    -RedirectStandardOutput (Join-Path $destinationPath 'compiler.stdout.log') `
    -RedirectStandardError (Join-Path $destinationPath 'compiler.stderr.log')
if($process.ExitCode -ne 0){throw 'PDH fallback compilation failed; staging is preserved.'}
if((Get-FileHash -LiteralPath $binary).Hash -ine $profile.BinarySha256){throw 'Compiled fallback differs from the reviewed binary; staging is preserved.'}
Copy-Item -LiteralPath $source -Destination (Join-Path $destinationPath 'SOURCE.recovery-pdh.c')
Copy-Item -LiteralPath (Join-Path $repo 'LICENSE') -Destination (Join-Path $destinationPath 'LICENSE.recovery-pdh.txt')
$profile | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $destinationPath 'pdh-fallback.json') -Encoding UTF8
[pscustomobject]@{Root=$destinationPath;BinarySha256=$profile.BinarySha256;Id=$profile.Id}
