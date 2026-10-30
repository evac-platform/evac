#Requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ArchivePath,
    [Parameter(Mandatory)][string]$ChromiumLicensePath,
    [Parameter(Mandatory)][string]$PackagingLicensePath,
    [Parameter(Mandatory)][string]$ThirdPartyNoticesPath,
    [string]$Destination,
    [string]$ProfilePath
)
$ErrorActionPreference='Stop'
$repositoryRoot=Split-Path -Parent $PSScriptRoot
if(-not $Destination) {$Destination=Join-Path $repositoryRoot 'work/portable-chromium/bundle'}
if(-not $ProfilePath) {$ProfilePath=Join-Path $repositoryRoot 'build/profiles/Chromium.amd64.json'}
$profile=Get-Content -LiteralPath $ProfilePath -Raw | ConvertFrom-Json
if($profile.Architecture -ne 'amd64' -or $profile.Version -notmatch '^\d+\.\d+\.\d+\.\d+$' -or
        $profile.ArchiveSha256 -notmatch '^[a-f0-9]{64}$' -or $profile.SourceUri -notmatch '^https://') {throw 'Unsupported browser acquisition profile.'}
if((Get-FileHash -LiteralPath $ArchivePath -Algorithm SHA256).Hash -ine $profile.ArchiveSha256) {throw 'Chromium archive SHA-256 does not match the pinned profile.'}
$credits=Get-Content -LiteralPath $ThirdPartyNoticesPath -Raw
if($credits.Length -lt 20000 -or $credits -notmatch '(?i)copyright' -or $credits -match '(?i)sample credits page') {
    throw 'Complete generated third-party notices are required; placeholder credits are not accepted.'
}
foreach($license in @($ChromiumLicensePath,$PackagingLicensePath)) {
    $text=Get-Content -LiteralPath $license -Raw
    if($text -notmatch '(?i)copyright' -or $text -notmatch '(?i)redistribution') {throw 'The exact upstream BSD notices are required.'}
}
$destinationPath=[IO.Path]::GetFullPath($Destination).TrimEnd('\','/')
if(Test-Path -LiteralPath $destinationPath) {throw 'Browser package destination already exists; select a new destination.'}
$repo=[IO.Path]::GetFullPath($repositoryRoot).TrimEnd('\','/')
if($destinationPath.StartsWith($repo+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase) -and
        -not $destinationPath.StartsWith((Join-Path $repo 'work')+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase) -and
        -not $destinationPath.StartsWith((Join-Path $repo 'dist')+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase)) {
    throw 'Generated browser packages inside the repository must remain under ignored work/ or dist/.'
}
$cursor=Split-Path -Parent $destinationPath
while($cursor) {
    if(Test-Path -LiteralPath $cursor) {
        $item=Get-Item -LiteralPath $cursor -Force
        if(($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {throw 'Browser destination ancestry contains a reparse point.'}
    }
    $parent=Split-Path -Parent $cursor;if($parent -eq $cursor){break};$cursor=$parent
}
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip=[IO.Compression.ZipFile]::OpenRead([IO.Path]::GetFullPath($ArchivePath))
try {
    $executables=@($zip.Entries | Where-Object {$_.FullName.Replace('\','/') -match '(^|/)chrome\.exe$'})
    if($executables.Count -ne 1) {throw 'The archive must contain one Chromium runtime root.'}
    $prefix=$executables[0].FullName.Replace('\','/').Substring(0,$executables[0].FullName.Length-'chrome.exe'.Length)
    $allowed=@('chrome.exe','chrome.dll','chrome_elf.dll','chrome_wer.dll','icudtl.dat','resources.pak',
        'chrome_100_percent.pak','chrome_200_percent.pak','v8_context_snapshot.bin','libEGL.dll','libGLESv2.dll',
        'vk_swiftshader.dll','vk_swiftshader_icd.json','vulkan-1.dll','dxcompiler.dll',($profile.Version+'.manifest'))
    [void][IO.Directory]::CreateDirectory($destinationPath)
    foreach($entry in $zip.Entries) {
        $entryName=$entry.FullName.Replace('\','/')
        if(-not $entryName.StartsWith($prefix,[StringComparison]::Ordinal)) {continue}
        $relative=$entryName.Substring($prefix.Length)
        if($relative -notin $allowed -and $relative -notmatch '^locales/en-US(?:_[A-Z]+)?\.pak$') {continue}
        if($entry.Length -gt 1GB) {throw 'Browser runtime entry exceeds its size limit.'}
        $target=[IO.Path]::GetFullPath((Join-Path $destinationPath $relative))
        if(-not $target.StartsWith($destinationPath+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase)) {throw 'Unsafe browser archive path.'}
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry,$target)
    }
}
finally {$zip.Dispose()}
Copy-Item -LiteralPath $ChromiumLicensePath -Destination (Join-Path $destinationPath 'LICENSE.chromium.txt')
Copy-Item -LiteralPath $PackagingLicensePath -Destination (Join-Path $destinationPath 'LICENSE.packaging.txt')
Copy-Item -LiteralPath $ThirdPartyNoticesPath -Destination (Join-Path $destinationPath 'THIRD_PARTY_NOTICES.html')
$records=@(Get-ChildItem -LiteralPath $destinationPath -File -Recurse | Sort-Object FullName | ForEach-Object {
    [pscustomobject][ordered]@{Path=($_.FullName.Substring($destinationPath.Length).TrimStart('\','/') -replace '\\','/')
        SizeBytes=[UInt64]$_.Length;Sha256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()}
})
$manifest=[pscustomobject][ordered]@{
    SchemaId='winpe-recovery.chromium-package';SchemaVersion='1.0';Architecture='amd64';Version=$profile.Version
    PackageRelease=$profile.PackageRelease;SourceUri=$profile.SourceUri;ArchiveSha256=$profile.ArchiveSha256
    Files=$records
}
$manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $destinationPath 'chromium-package.json') -Encoding UTF8
Import-Module (Join-Path $repositoryRoot 'src/Browser/Recovery.Browser.psd1') -Force
Get-RecoveryChromiumPackage -Root $destinationPath
