#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

function Assert-BrowserPlainPath {
    param([string]$Path)
    $cursor=[IO.Path]::GetFullPath($Path)
    while(-not [string]::IsNullOrWhiteSpace($cursor)) {
        $item=Get-Item -LiteralPath $cursor -Force -ErrorAction Stop
        if(($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Browser package paths must not traverse reparse points.' }
        $parent=Split-Path -Parent $cursor
        if($parent -eq $cursor) {break};$cursor=$parent
    }
}

function Get-BrowserFiles {
    param([string]$Root)
    $pending=New-Object 'System.Collections.Generic.Queue[string]'
    $pending.Enqueue($Root)
    while($pending.Count -gt 0) {
        foreach($item in @(Get-ChildItem -LiteralPath $pending.Dequeue() -Force -ErrorAction Stop)) {
            if(($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Browser packages must not contain reparse points.' }
            if($item.PSIsContainer) {$pending.Enqueue($item.FullName)} else {$item}
        }
    }
}

function Test-BrowserAmd64Executable {
    param([string]$Path)
    $stream=[IO.File]::OpenRead($Path)
    try {
        $reader=New-Object IO.BinaryReader -ArgumentList $stream
        if($stream.Length -lt 64 -or $reader.ReadUInt16() -ne 0x5a4d) {throw 'Chromium executable is not a PE image.'}
        $stream.Position=60;$offset=$reader.ReadUInt32()
        if($offset -gt 1MB -or ([UInt64]$offset+6) -gt $stream.Length) {throw 'Chromium PE header is invalid.'}
        $stream.Position=$offset
        if($reader.ReadUInt32() -ne 0x00004550 -or $reader.ReadUInt16() -ne 0x8664) {throw 'Chromium requires an AMD64 executable.'}
    }
    finally {$stream.Dispose()}
}

function Get-RecoveryChromiumPackage {
    <# Validates an explicitly prepared bundle; never discovers an installed browser. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Root)
    $rootPath=[IO.Path]::GetFullPath($Root).TrimEnd('\','/')
    if(-not (Test-Path -LiteralPath (Join-Path $rootPath 'chromium-package.json') -PathType Leaf)) {
        throw 'Chromium is not included in this recovery image. Include the optional browser package when rebuilding.'
    }
    Assert-BrowserPlainPath $rootPath
    $manifestPath=Join-Path $rootPath 'chromium-package.json'
    Assert-BrowserPlainPath $manifestPath
    if((Get-Item -LiteralPath $manifestPath).Length -gt 1MB) {throw 'Browser manifest exceeds its size limit.'}
    $manifest=Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json -ErrorAction Stop
    if($manifest.SchemaId -ne 'winpe-recovery.chromium-package' -or $manifest.SchemaVersion -ne '1.0' -or
            $manifest.Architecture -ne 'amd64' -or $manifest.Version -notmatch '^\d+\.\d+\.\d+\.\d+$' -or
            $manifest.ArchiveSha256 -notmatch '^[a-f0-9]{64}$') {throw 'Unsupported Chromium package manifest.'}
    [Uri]$uri=$null
    if(-not [Uri]::TryCreate([string]$manifest.SourceUri,[UriKind]::Absolute,[ref]$uri) -or
            $uri.Scheme -ne 'https' -or $uri.UserInfo -or $uri.Fragment) {throw 'Browser provenance requires a credential-free HTTPS source URI.'}
    $required=@('chrome.exe','chrome.dll','chrome_elf.dll','icudtl.dat','resources.pak','locales/en-US.pak',
        'LICENSE.chromium.txt','LICENSE.packaging.txt','THIRD_PARTY_NOTICES.html')
    $seen=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach($file in @($manifest.Files)) {
        $relative=[string]$file.Path
        if($relative -notmatch '^[A-Za-z0-9_. -]+(?:/[A-Za-z0-9_. -]+)*$' -or
                $relative -match '(^|/)\.\.?(/|$)' -or -not $seen.Add($relative) -or
                $file.Sha256 -notmatch '^[a-f0-9]{64}$' -or $relative -ieq 'chromium-package.json') {
            throw 'Browser manifest contains an unsafe, duplicate or invalid file record.'
        }
        if($relative -match '(?i)(^|/)(d3dcompiler_.*|widevine.*|kernel32|kernelbase|ntdll|user32|ole32|oleacc|avrt|mmdevapi|dxgi|d3d11|d3d10warp|dcomp)\.dll$' -or
                ($relative -match '(?i)(^|/)pdh\.dll$' -and $relative -ine 'pdh.dll')) {
            throw 'Browser package contains an excluded proprietary or Windows dependency.'
        }
        $path=Join-Path $rootPath ($relative -replace '/', [IO.Path]::DirectorySeparatorChar)
        Assert-BrowserPlainPath $path
        $item=Get-Item -LiteralPath $path -Force -ErrorAction Stop
        if($item.PSIsContainer -or [UInt64]$item.Length -ne [UInt64]$file.SizeBytes -or
                (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ine $file.Sha256) {
            throw "Chromium package file failed verification: $relative"
        }
    }
    if(@($required | Where-Object {-not $seen.Contains($_)}).Count -ne 0) {throw 'Chromium runtime files or license notices are incomplete.'}
    $compatibilityId=$null
    $compatibilityProperty=$manifest.PSObject.Properties['Compatibility']
    if($seen.Contains('pdh.dll') -or $null -ne $compatibilityProperty){
        $expected=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Compatibility/pdh-profile.json') -Raw | ConvertFrom-Json
        if($null -eq $compatibilityProperty -or $null -eq $compatibilityProperty.Value){throw 'PDH DLL requires reviewed project compatibility provenance.'}
        $compatibility=$compatibilityProperty.Value
        if($manifest.Version -ne $expected.ChromiumVersion -or $compatibility.Id -ne $expected.Id -or
                $compatibility.License -ne $expected.License -or $compatibility.BinarySha256 -ne $expected.BinarySha256 -or
                $compatibility.SourceSha256 -ne $expected.SourceSha256){throw 'Unsupported browser compatibility provenance.'}
        foreach($entry in @(@{Name='pdh.dll';Hash=$expected.BinarySha256},@{Name='chrome.dll';Hash=$expected.ChromiumDllSha256},
                @{Name='SOURCE.recovery-pdh.c';Hash=$expected.SourceSha256},@{Name='LICENSE.recovery-pdh.txt';Hash=$expected.LicenseSha256})){
            $record=@($manifest.Files | Where-Object {$_.Path -ieq $entry.Name})
            if($record.Count -ne 1 -or $record[0].Sha256 -ine $entry.Hash){throw 'Browser compatibility files differ from the reviewed implementation.'}
        }
        $compatibilityId=[string]$expected.Id
    }
    $actual=@(Get-BrowserFiles $rootPath)
    if($actual.Count -ne ($seen.Count+1)) {throw 'Browser package contains unlisted files; profiles must remain outside the package.'}
    $credits=Get-Content -LiteralPath (Join-Path $rootPath 'THIRD_PARTY_NOTICES.html') -Raw
    if($credits.Length -lt 20000 -or $credits -notmatch '(?i)copyright' -or $credits -match '(?i)sample credits page') {
        throw 'Chromium third-party notices are missing or a placeholder.'
    }
    $executable=Join-Path $rootPath 'chrome.exe'
    Test-BrowserAmd64Executable $executable
    return [pscustomobject]@{Root=$rootPath;ExecutablePath=$executable;Version=[string]$manifest.Version
        ArchiveSha256=[string]$manifest.ArchiveSha256;Files=@($manifest.Files);CompatibilityId=$compatibilityId;ManifestSha256=(Get-FileHash $manifestPath -Algorithm SHA256).Hash.ToLowerInvariant()}
}

function Invoke-RecoveryChromiumProcess {
    param([string]$Executable,[string]$ProfilePath,[string]$WorkingDirectory,[switch]$WinPeSoftware)
    $arguments=@(( '--user-data-dir="{0}"' -f $ProfilePath),'--incognito','--no-first-run',
        '--no-default-browser-check','--disable-background-networking','--disable-component-update',
        '--disable-sync','--disable-extensions')
    if($WinPeSoftware){
        $arguments+=@('--use-gl=disabled','--disable-gpu','--disable-gpu-compositing','--disable-software-rasterizer',
            '--disable-direct-composition','--disable-skia-graphite','--disable-features=RemoveRedirectionBitmap,SkiaGraphite,Vulkan',
            '--disable-gpu-process-for-dx12-info-collection')
    }
    $arguments+=@('--new-window','about:blank')
    Start-Process -FilePath $Executable -WorkingDirectory $WorkingDirectory -WindowStyle Normal `
        -ArgumentList $arguments `
        -Wait -PassThru -ErrorAction Stop
}

function Get-RecoveryBrowserRuntimeRoot {
    [Environment]::GetEnvironmentVariable('SystemRoot')
}

function Start-RecoveryChromium {
    <# Launches only the bundled browser, with an isolated recovery-runtime profile. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$PlatformContext)
    if($null -eq $PlatformContext.Environment -or $PlatformContext.Environment.IsWinPE -ne $true) {
        throw 'This browser action requires an active WinPE session.'
    }
    $package=Get-RecoveryChromiumPackage -Root (Join-Path $PlatformContext.PlatformRoot 'tools/chromium')
    $systemRoot=Get-RecoveryBrowserRuntimeRoot
    if([string]::IsNullOrWhiteSpace($systemRoot)) {throw 'The recovery runtime directory is unavailable.'}
    $profileParent=[IO.Path]::GetFullPath((Join-Path $systemRoot 'Temp/RecoveryChromium'))
    $profile=[IO.Path]::GetFullPath((Join-Path $profileParent ([Guid]::NewGuid().ToString('D'))))
    [void][IO.Directory]::CreateDirectory($profileParent)
    Assert-BrowserPlainPath $profileParent
    if(-not $profile.StartsWith($profileParent+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase) -or
            (Test-Path -LiteralPath $profile)) {throw 'Browser profile isolation failed.'}
    [void][IO.Directory]::CreateDirectory($profile)
    $cleaned=$false
    try {
        $process=Invoke-RecoveryChromiumProcess -Executable $package.ExecutablePath -ProfilePath $profile -WorkingDirectory $package.Root `
            -WinPeSoftware:($package.CompatibilityId -eq 'winpe-software-pdh-unavailable-v1')
        if($process.ExitCode -ne 0) {throw ('Chromium exited with code {0}; WinPE browser compatibility is not qualified for this package.' -f $process.ExitCode)}
    }
    finally {
        # Delete only the exact GUID directory created by this invocation.
        if($profile.StartsWith($profileParent+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase) -and
                [IO.Path]::GetFileName($profile) -match '^[0-9a-f-]{36}$') {
            try {
                Assert-BrowserPlainPath $profile
                [void]@(Get-BrowserFiles $profile)
                Remove-Item -LiteralPath $profile -Recurse -Force -ErrorAction Stop
                $cleaned=$true
            }
            catch { $cleaned=$false }
        }
    }
    return [pscustomobject]@{Tool='Chromium';Version=$package.Version;ProcessId=$process.Id
        ReturnedToTui=$true;TemporaryProfile=$true;ProfileCleanupSucceeded=$cleaned;SandboxDisabled=$false;CompatibilityId=$package.CompatibilityId}
}

Export-ModuleMember -Function @('Get-RecoveryChromiumPackage','Start-RecoveryChromium')
