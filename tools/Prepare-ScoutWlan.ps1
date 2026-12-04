#Requires -Version 5.1
<#
.SYNOPSIS
Prepares an experimental WLAN package from a licensed Windows install you operate.

.DESCRIPTION
Copies the Wi-Fi service files that stock WinPE lacks from a Windows installation
(this machine by default), exports the matching service registrations as data,
and writes wlan-package.json with SHA-256 hashes. The output is Microsoft
binaries for local use only: keep it under the ignored work/ tree, never commit
or redistribute it. It is not part of any build until passed as -WlanRoot, and
is unqualified until booted with a real Wi-Fi adapter.
#>
[CmdletBinding()]
param(
    [string]$WindowsRoot = $env:SystemRoot,
    [string]$Destination,
    [guid]$InstalledPrepId = [guid]::Empty
)
$ErrorActionPreference='Stop'
$repositoryRoot=Split-Path -Parent $PSScriptRoot
$resultDir=$null
if ($InstalledPrepId -ne [guid]::Empty) {
    $installRoot = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'EVAC'
    if ($Destination -or $PSBoundParameters.ContainsKey('WindowsRoot') -or $repositoryRoot -ne $installRoot) {
        throw 'Elevated Wi-Fi preparation requires the default Builder installation.'
    }
    foreach ($p in @((Split-Path -Parent $installRoot),$installRoot,$PSScriptRoot,$PSCommandPath)) {
        if ((Get-Item -LiteralPath $p -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Redirected installation refused.' }
    }
    $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Administrator approval is required.' }
    $WindowsRoot = [Environment]::GetFolderPath('Windows')
    $resultDir = Join-Path $installRoot ('WlanPrep-' + $InstalledPrepId.ToString('N'))
    New-Item -Path $resultDir -ItemType Directory -ErrorAction Stop | Out-Null
    $Destination = Join-Path $resultDir 'bundle'
}
try {
if(-not $Destination) {$Destination=Join-Path $repositoryRoot 'work/wlan-package/bundle'}
$workRoot=[IO.Path]::GetFullPath((Join-Path $repositoryRoot 'work')).TrimEnd('\')+'\'
$programData=if($env:ProgramData){$env:ProgramData}else{'C:\ProgramData'}
$dataRoot=[IO.Path]::GetFullPath((Join-Path $programData 'EVAC')).TrimEnd('\')+'\'
$destinationPath=[IO.Path]::GetFullPath($Destination)
if(($InstalledPrepId -eq [guid]::Empty) -and -not ($destinationPath.StartsWith($workRoot,[StringComparison]::OrdinalIgnoreCase) -or
        $destinationPath.StartsWith($dataRoot,[StringComparison]::OrdinalIgnoreCase))) {
    throw 'The WLAN package contains Windows binaries and must be written under the ignored work/ directory or the local EVAC data folder.'
}
$existingManifest = Join-Path $destinationPath 'wlan-package.json'
if (Test-Path -LiteralPath $existingManifest) {
    throw "A WLAN manifest already exists: $existingManifest. Leave the existing bundle in place."
}
# Prepare in a separate sibling first. A failed export must not poison the next attempt.
$stagingPath = $destinationPath + '.staging-' + [Guid]::NewGuid().ToString('N')
$system32=Join-Path $WindowsRoot 'System32'
if(-not (Test-Path -LiteralPath (Join-Path $system32 'wlansvc.dll'))) {throw "No WLAN service found under $system32."}

$required=@('System32/wlansvc.dll','System32/wlanapi.dll','System32/wlanmsm.dll','System32/drivers/nwifi.sys')
$candidates=@(
    'wlansvc.dll','wlanapi.dll','wlanmsm.dll','wlanext.exe','wlancfg.dll','wlanhlp.dll','wlansec.dll',
    'l2nacp.dll','onex.dll','eappcfg.dll','eappprxy.dll','eapphost.dll','drivers/nwifi.sys',
    'drivers/WifiCx.sys','drivers/WdiWiFi.sys','drivers/NetAdapterCx.sys',
    'en-US/wlansvc.dll.mui','en-US/wlanapi.dll.mui','en-US/wlancfg.dll.mui','en-US/wlanext.exe.mui')
$files=New-Object System.Collections.Generic.List[object]
foreach($relative in $candidates) {
    $source=Join-Path $system32 ($relative -replace '/', '\')
    $target='System32/'+$relative
    if(-not (Test-Path -LiteralPath $source -PathType Leaf)) {
        if($required -contains $target) {throw "Required file not found: $source"}
        Write-Warning "Skipping missing optional file: $source"
        continue
    }
    $packagePath='files/'+$target
    $copy=Join-Path $stagingPath ($packagePath -replace '/', '\')
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $copy))
    Copy-Item -LiteralPath $source -Destination $copy
    $files.Add([ordered]@{Path=$packagePath;Target=$target;SizeBytes=(Get-Item -LiteralPath $copy).Length
            Sha256=(Get-FileHash -LiteralPath $copy -Algorithm SHA256).Hash.ToLowerInvariant()})
}

function Export-ServiceKey {
    param([Microsoft.Win32.RegistryKey]$Key,[string]$SubKey,[string]$ServiceName)
    $values=foreach($name in $Key.GetValueNames()) {
        $kind=$Key.GetValueKind($name)
        $data=$Key.GetValue($name,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        switch($kind) {
            'String' {[ordered]@{Name=$name;Kind='String';Data=[string]$data}}
            'ExpandString' {[ordered]@{Name=$name;Kind='ExpandString';Data=[string]$data}}
            'MultiString' {[ordered]@{Name=$name;Kind='MultiString';Data=@($data)}}
            'DWord' {[ordered]@{Name=$name;Kind='DWord';Data=[Int64][UInt32][BitConverter]::ToUInt32([BitConverter]::GetBytes([Int32]$data),0)}}
            'QWord' {[ordered]@{Name=$name;Kind='QWord';Data=([UInt64][BitConverter]::ToUInt64([BitConverter]::GetBytes([Int64]$data),0)).ToString()}}
            'Binary' {[ordered]@{Name=$name;Kind='Binary';Data=[Convert]::ToBase64String([byte[]]$data)}}
            default {Write-Warning "Skipping unsupported registry value kind $kind in $SubKey\$name."}
        }
    }
    [ordered]@{SubKey=$SubKey;Values=@($values)}
    foreach($child in $Key.GetSubKeyNames()) {
        # These keys contain host runtime state, not portable service configuration.
        if ($child -in @('State','SharedState')) { continue }
        $path = if ($SubKey) { $SubKey+'\'+$child } else { $child }
        try { $handle = $Key.OpenSubKey($child) }
        catch { throw "Cannot read WLAN service configuration $ServiceName\${path}: $($_.Exception.Message)" }
        if ($null -eq $handle) { throw "WLAN service configuration disappeared: $ServiceName\$path." }
        try { Export-ServiceKey -Key $handle -SubKey $path -ServiceName $ServiceName } finally { $handle.Dispose() }
    }
}

$services=New-Object System.Collections.Generic.List[object]
$groups=New-Object System.Collections.Generic.List[object]
foreach($name in @('NativeWifiP','EapHost','WlanSvc','NetAdapterCx','WifiCx','WdiWiFi')) {
    $key=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Services\$name")
    if($null -eq $key) {throw "Service $name is not registered on this host."}
    try {
        $type=[int]$key.GetValue('Type')
        $kind=if(($type -band 3) -ne 0) {'Driver'} else {'Service'}
        $services.Add([ordered]@{Name=$name;Kind=$kind;Keys=@(Export-ServiceKey -Key $key -SubKey '' -ServiceName $name)})
        $imagePath=[string]$key.GetValue('ImagePath',$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        if($imagePath -match '(?i)svchost\.exe\s+-k\s+(\S+)') {$groups.Add([ordered]@{Group=$Matches[1];Service=$name})}
    }
    finally {$key.Dispose()}
}

$build=(Get-Item -LiteralPath (Join-Path $system32 'wlansvc.dll')).VersionInfo.ProductVersion
$manifest=[ordered]@{
    SchemaId='evac.wlan-package';SchemaVersion='1.0';Architecture='amd64'
    SourceBuild=($build -replace '[^\d.].*$','')
    PreparedAtUtc=[DateTime]::UtcNow.ToString('o')
    Notice='Microsoft binaries from a licensed Windows install. Local use only; do not commit or redistribute.'
    Files=$files.ToArray();Services=$services.ToArray();SvchostGroups=$groups.ToArray()
    StartOrder=@('NativeWifiP','EapHost','WlanSvc')
}
$manifest | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath (Join-Path $stagingPath 'wlan-package.json') -Encoding UTF8
# Serialize the publish step so concurrent retries cannot replace a ready bundle.
$publishMutex = New-Object Threading.Mutex($false,'Local\EVACScoutWlanPreparation')
$publishLocked = $false
try {
    try { $publishLocked = $publishMutex.WaitOne(10000) }
    catch [Threading.AbandonedMutexException] { $publishLocked = $true }
    if (-not $publishLocked) { throw 'Another Wi-Fi preparation is publishing a bundle. Try again.' }
    if (Test-Path -LiteralPath $existingManifest) { throw "A WLAN manifest already exists: $existingManifest." }
    if (Test-Path -LiteralPath $destinationPath) {
        $existing = Get-Item -LiteralPath $destinationPath
        if (-not $existing.PSIsContainer -or ($existing.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Unsafe Wi-Fi bundle destination: $destinationPath"
        }
        $backup = $destinationPath + '-incomplete-' + [Guid]::NewGuid().ToString('N')
        [IO.Directory]::Move($destinationPath,$backup)
        Write-Warning "Preserved the incomplete Wi-Fi bundle at $backup."
    }
    [IO.Directory]::Move($stagingPath,$destinationPath)
} finally {
    if ($publishLocked) { $publishMutex.ReleaseMutex() }
    $publishMutex.Dispose()
}
Write-Host ("Prepared {0} files and {1} services (source build {2}) at {3}" -f $files.Count,$services.Count,$manifest.SourceBuild,$destinationPath)

} catch {
    if ($resultDir) { [IO.File]::WriteAllText((Join-Path $resultDir 'error.txt'),$_.Exception.Message) }
    throw
}
