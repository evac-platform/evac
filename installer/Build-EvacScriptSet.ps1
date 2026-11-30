#Requires -Version 5.1
<# Package only committed project sources; never publish or fetch branches. #>
[CmdletBinding()]
param([string]$OutputDirectory)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$root = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $root 'build/Scout.ScriptSetUpdate.psm1') -Force
$git = (Get-Command git -ErrorAction Stop).Source
if (@(& $git -C $root status --porcelain).Count -or $LASTEXITCODE -ne 0) { throw 'Script packaging requires a clean committed tree.' }
$commit = (& $git -C $root rev-parse HEAD).Trim()
$version = [string](Import-PowerShellDataFile -LiteralPath (Join-Path $root 'launcher/config.psd1')).Platform.Version
[void](ConvertTo-ScoutScriptVersion $version)
$tagged = @(& $git -C $root rev-parse --verify ('refs/tags/scout-v' + $version + '^{commit}') 2>$null)
if ($LASTEXITCODE -ne 0 -or $tagged.Count -ne 1 -or $tagged[0] -cne $commit) { throw 'HEAD must be the matching scout-v release tag.' }
$onMain = $false
$mainRefs = @(& $git -C $root for-each-ref '--format=%(refname)' refs/heads/main refs/remotes/origin/main)
foreach ($main in $mainRefs) {
    & $git -C $root merge-base --is-ancestor $commit $main 2>$null
    if ($LASTEXITCODE -eq 0) { $onMain = $true }
}
if (-not $onMain) { throw 'The release tag must point to a commit on main.' }
$paths = @(& $git -C $root ls-tree -r --name-only $commit | Where-Object { Test-ScoutScriptPayloadPath $_ })
if ($LASTEXITCODE -ne 0) { throw 'Cannot enumerate committed script files.' }
$metadata = Import-PowerShellDataFile -LiteralPath (Join-Path $root 'build/ScriptSet.psd1')
if (-not $OutputDirectory) { $OutputDirectory = Join-Path $root 'dist' }
[void][IO.Directory]::CreateDirectory($OutputDirectory)
$output = Join-Path $OutputDirectory "EVAC-Scripts-$version.zip"
if (Test-Path -LiteralPath $output) { throw 'Script archive already exists; choose a new output folder.' }
$scratch = Join-Path $root ('work/script-packaging/' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($scratch)
$sourceZip = Join-Path $scratch 'committed.zip'
& $git -C $root archive --format=zip ('--output=' + $sourceZip) $commit -- @paths
if ($LASTEXITCODE -ne 0) { throw 'Cannot archive the committed tree.' }
Add-Type -AssemblyName System.IO.Compression.FileSystem
$source = [IO.Compression.ZipFile]::OpenRead($sourceZip)
$destination = [IO.Compression.ZipFile]::Open($output, 'Create')
try {
    $files = @()
    foreach ($entry in @($source.Entries | Where-Object { -not $_.FullName.EndsWith('/') } | Sort-Object FullName)) {
        $copy = $destination.CreateEntry($entry.FullName, [IO.Compression.CompressionLevel]::Optimal)
        $copy.LastWriteTime = $entry.LastWriteTime
        $inputStream = $entry.Open(); $outputStream = $copy.Open()
        try { $inputStream.CopyTo($outputStream) } finally { $inputStream.Dispose(); $outputStream.Dispose() }
        $hashStream = $entry.Open(); $hash = [Security.Cryptography.SHA256]::Create()
        try { $sha = ([BitConverter]::ToString($hash.ComputeHash($hashStream))).Replace('-', '').ToLowerInvariant() }
        finally { $hashStream.Dispose(); $hash.Dispose() }
        $files += [pscustomobject]@{ Path = $entry.FullName; SizeBytes = $entry.Length; Sha256 = $sha }
    }
    $manifest = [ordered]@{ SchemaVersion = 1; Version = $version; MinimumBuilderVersion = $metadata.MinimumBuilderVersion; SourceCommit = $commit; Files = $files }
    Assert-ScoutScriptManifest ([pscustomobject]$manifest) $version
    $manifestEntry = $destination.CreateEntry('script-set.json')
    $manifestEntry.LastWriteTime = $source.Entries[0].LastWriteTime
    $writer = New-Object IO.StreamWriter($manifestEntry.Open(), (New-Object Text.UTF8Encoding($false)))
    try { $writer.Write(($manifest | ConvertTo-Json -Depth 6)) } finally { $writer.Dispose() }
}
finally { $source.Dispose(); $destination.Dispose() }
$sha256 = (Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash.ToLowerInvariant()
$release = [pscustomobject]@{ Version = $version; Sha256 = $sha256 }
[void](Get-ScoutScriptArchiveManifest $output $release)
Remove-Item -LiteralPath $scratch -Recurse -Force
[pscustomobject]@{ Path = $output; Version = $version; MinimumBuilderVersion = $metadata.MinimumBuilderVersion; SourceCommit = $commit; Sha256 = $sha256 }
