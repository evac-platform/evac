#Requires -Version 5.1
Describe 'Portable recovery browser' {
    BeforeAll {
        $root=Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Browser/Prime.Browser.psd1') -Force
        function Update-TestBrowserManifest {
            $records=@(Get-ChildItem -LiteralPath $script:bundle -File -Recurse | Where-Object Name -ne 'chromium-package.json' | Sort-Object FullName | ForEach-Object {
                [pscustomobject]@{Path=($_.FullName.Substring($script:bundle.Length).TrimStart('\','/') -replace '\\','/')
                    SizeBytes=[UInt64]$_.Length;Sha256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()}
            })
            $script:manifest=[pscustomobject]@{SchemaId='evac.chromium-package';SchemaVersion='1.0';Architecture='amd64'
                Version='156.0.8078.47';SourceUri='https://example.invalid/browser.zip';ArchiveSha256=('a'*64);Files=$records}
            $script:manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $script:bundle 'chromium-package.json') -Encoding UTF8
        }
        function Add-TestBrowserCompatibility {
            $expected=Get-Content (Join-Path $root 'src/Browser/Compatibility/pdh-profile.json') -Raw | ConvertFrom-Json
            Copy-Item -LiteralPath (Join-Path $root 'src/Browser/Compatibility/pdh_unavailable.c') -Destination (Join-Path $script:bundle 'SOURCE.recovery-pdh.c')
            Copy-Item -LiteralPath (Join-Path $root 'LICENSE') -Destination (Join-Path $script:bundle 'LICENSE.recovery-pdh.txt')
            Set-Content -LiteralPath (Join-Path $script:bundle 'pdh.dll') -Value 'mock native adapter; never executed'
            Update-TestBrowserManifest
            ($script:manifest.Files | Where-Object Path -eq 'pdh.dll').Sha256=$expected.BinarySha256
            ($script:manifest.Files | Where-Object Path -eq 'chrome.dll').Sha256=$expected.ChromiumDllSha256
            $script:manifest | Add-Member -NotePropertyName Compatibility -NotePropertyValue ([pscustomobject]@{
                Id=$expected.Id;License=$expected.License;BinarySha256=$expected.BinarySha256;SourceSha256=$expected.SourceSha256})
            $script:manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $script:bundle 'chromium-package.json') -Encoding UTF8
            Mock -ModuleName Prime.Browser Get-FileHash {
                if($LiteralPath){Microsoft.PowerShell.Utility\Get-FileHash -LiteralPath $LiteralPath -Algorithm SHA256}
                else{Microsoft.PowerShell.Utility\Get-FileHash -Path $Path -Algorithm SHA256}
            }
            Mock -ModuleName Prime.Browser Get-FileHash {[pscustomobject]@{Hash='4e93ae55914ff0c09ef18b69a795f899ffafbf48e54526dd101a05296162ab30'}} -ParameterFilter {
                [IO.Path]::GetFileName($LiteralPath) -eq 'pdh.dll'
            }
            Mock -ModuleName Prime.Browser Get-FileHash {[pscustomobject]@{Hash='f6eafdd30e2633b06f628a0577c189b9be47a4938218aecf55bfad1040af73f3'}} -ParameterFilter {
                [IO.Path]::GetFileName($LiteralPath) -eq 'chrome.dll'
            }
        }
    }
    BeforeEach {
        $script:platform=Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:bundle=Join-Path $script:platform 'tools/chromium'
        [void](New-Item -ItemType Directory -Path (Join-Path $script:bundle 'locales') -Force)
        foreach($name in @('chrome.dll','chrome_elf.dll','icudtl.dat','resources.pak','locales/en-US.pak')) {
            Set-Content -LiteralPath (Join-Path $script:bundle $name) -Value 'test data'
        }
        $pe=New-Object byte[] 512;$pe[0]=0x4d;$pe[1]=0x5a
        [BitConverter]::GetBytes([int]128).CopyTo($pe,60)
        $pe[128]=0x50;$pe[129]=0x45;$pe[132]=0x64;$pe[133]=0x86
        [IO.File]::WriteAllBytes((Join-Path $script:bundle 'chrome.exe'),$pe)
        foreach($name in @('LICENSE.chromium.txt','LICENSE.packaging.txt')) {Set-Content -LiteralPath (Join-Path $script:bundle $name) -Value 'Copyright test. Redistribution conditions.'}
        Set-Content -LiteralPath (Join-Path $script:bundle 'THIRD_PARTY_NOTICES.html') -Value ('Copyright notices. '*1500)
        Update-TestBrowserManifest
        $script:runtimeRoot=Join-Path $script:platform 'runtime'
        [void](New-Item -ItemType Directory -Path $script:runtimeRoot -Force)
        Mock -ModuleName Prime.Browser Get-PrimeBrowserRuntimeRoot {$script:runtimeRoot}
        $script:context=[pscustomobject]@{PlatformRoot=$script:platform;Environment=[pscustomobject]@{IsWinPE=$true}}
        Mock -ModuleName Prime.Browser Invoke-PrimeChromiumProcess {[pscustomobject]@{Id=123;ExitCode=0}}
    }
    It 'verifies package provenance, notices, complete file hashes and AMD64 image' {
        $package=Get-PrimeChromiumPackage -Root $script:bundle
        $package.Version | Should -Be '156.0.8078.47'
        $package.ManifestSha256 | Should -Match '^[a-f0-9]{64}$'
        $package.ExecutablePath | Should -Be (Join-Path $script:bundle 'chrome.exe')
    }
    It 'includes only an explicitly selected package in build planning and hashes its payload' {
        Import-Module (Join-Path $root 'build/Scout.BuildPlanning.psd1') -Force
        [void](New-Item -ItemType Directory -Path (Join-Path $script:platform 'launcher') -Force)
        [void](New-Item -ItemType Directory -Path (Join-Path $script:platform 'src') -Force)
        $source=Join-Path $TestDrive 'source.wim'
        Set-Content -LiteralPath $source -Value 'test source'
        $plain=New-ScoutImageBuildPlan -SourceWim $source -ImageIndex 1 -PlatformRoot $script:platform
        $plain.ChromiumRoot | Should -BeNullOrEmpty
        @($plain.PayloadFiles | Where-Object RelativePath -like 'tools/chromium/*').Count | Should -Be 0
        $plan=New-ScoutImageBuildPlan -SourceWim $source -ImageIndex 1 -PlatformRoot $script:platform -ChromiumRoot $script:bundle
        $files=@($plan.PayloadFiles | Where-Object RelativePath -like 'tools/chromium/*')
        $files.Count | Should -Be ($script:manifest.Files.Count+1)
        $files.Sha256 | ForEach-Object {$_ | Should -Match '^[a-f0-9]{64}$'}
        $plan.PlannedMutations.Action | Should -Contain 'CopyChromiumPackage'
    }
    It 'prepares a pinned runtime archive while excluding installers and Microsoft DLLs' {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        Set-Content -LiteralPath (Join-Path $script:bundle 'D3DCompiler_47.dll') -Value 'must not ship'
        Set-Content -LiteralPath (Join-Path $script:bundle 'setup.exe') -Value 'must not ship'
        $archive=Join-Path $TestDrive ([guid]::NewGuid().ToString() + '.zip')
        [IO.Compression.ZipFile]::CreateFromDirectory($script:bundle,$archive)
        $profile=Join-Path $TestDrive ([guid]::NewGuid().ToString() + '.json')
        @{Architecture='amd64';Version='156.0.8078.47';PackageRelease='fixture';SourceUri='https://example.invalid/browser.zip'
          ArchiveSha256=(Get-FileHash $archive -Algorithm SHA256).Hash.ToLowerInvariant()} |
            ConvertTo-Json | Set-Content -LiteralPath $profile
        $arguments=@{ArchivePath=$archive;ProfilePath=$profile;Destination=(Join-Path $TestDrive ([guid]::NewGuid().ToString()))
            ChromiumLicensePath=(Join-Path $script:bundle 'LICENSE.chromium.txt')
            PackagingLicensePath=(Join-Path $script:bundle 'LICENSE.packaging.txt')
            ThirdPartyNoticesPath=(Join-Path $script:bundle 'THIRD_PARTY_NOTICES.html')}
        $prepared=& (Join-Path $root 'tools/Prepare-ScoutChromium.ps1') @arguments
        $prepared.Version | Should -Be '156.0.8078.47'
        Test-Path (Join-Path $prepared.Root 'D3DCompiler_47.dll') | Should -BeFalse
        Test-Path (Join-Path $prepared.Root 'setup.exe') | Should -BeFalse
        {& (Join-Path $root 'tools/Prepare-ScoutChromium.ps1') @arguments} | Should -Throw '*already exists*'
        Add-Content -LiteralPath $archive -Value 'tamper'
        {& (Join-Path $root 'tools/Prepare-ScoutChromium.ps1') @arguments} | Should -Throw '*SHA-256*'
    }
    It 'rejects changed runtime files before launching' {
        Add-Content -LiteralPath (Join-Path $script:bundle 'chrome.dll') -Value 'changed'
        {Start-PrimeChromium -PlatformContext $script:context} | Should -Throw '*verification*'
        Should -Invoke -ModuleName Prime.Browser Invoke-PrimeChromiumProcess -Times 0
    }
    It 'rejects unlisted profile or other files inside the immutable bundle' {
        Set-Content -LiteralPath (Join-Path $script:bundle 'cookies') -Value 'not a package file'
        {Get-PrimeChromiumPackage -Root $script:bundle} | Should -Throw '*unlisted files*'
    }
    It 'rejects a PDH DLL without project provenance even if its file hash matches' {
        Set-Content -LiteralPath (Join-Path $script:bundle 'pdh.dll') -Value 'not a reviewed adapter'
        Update-TestBrowserManifest
        {Get-PrimeChromiumPackage -Root $script:bundle} | Should -Throw '*compatibility provenance*'
    }
    It 'selects software mode only for the pinned browser and reviewed adapter' {
        Add-TestBrowserCompatibility
        $package=Get-PrimeChromiumPackage -Root $script:bundle
        $package.CompatibilityId | Should -Be 'winpe-software-pdh-unavailable-v1'
        $result=Start-PrimeChromium -PlatformContext $script:context
        $result.CompatibilityId | Should -Be 'winpe-software-pdh-unavailable-v1'
        Should -Invoke -ModuleName Prime.Browser Invoke-PrimeChromiumProcess -Times 1 -ParameterFilter {$WinPeSoftware}
    }
    It 'rejects incomplete or altered compatibility provenance' -ForEach @(
        @{Change='License'},@{Change='Id'},@{Change='Version'},@{Change='Source'},@{Change='Binary'},@{Change='Browser'}) {
        Add-TestBrowserCompatibility
        switch($Change){
            'License' {$script:manifest.Compatibility.License='unknown'}
            'Id' {$script:manifest.Compatibility.Id='unreviewed'}
            'Version' {$script:manifest.Version='157.0.0.0'}
            'Source' {($script:manifest.Files | Where-Object Path -eq 'SOURCE.recovery-pdh.c').Sha256=('b'*64)}
            'Binary' {($script:manifest.Files | Where-Object Path -eq 'pdh.dll').Sha256=('b'*64)}
            'Browser' {($script:manifest.Files | Where-Object Path -eq 'chrome.dll').Sha256=('b'*64)}
        }
        $script:manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $script:bundle 'chromium-package.json')
        {Start-PrimeChromium -PlatformContext $script:context} | Should -Throw
        Should -Invoke -ModuleName Prime.Browser Invoke-PrimeChromiumProcess -Times 0
    }
    It 'rejects borrowed Windows graphics DLLs even when listed and hashed' -ForEach @(@{DllName='dxgi.dll'},@{DllName='d3d11.dll'},@{DllName='dcomp.dll'}) {
        Set-Content -LiteralPath (Join-Path $script:bundle $DllName) -Value 'not redistributable'
        Update-TestBrowserManifest
        {Get-PrimeChromiumPackage -Root $script:bundle} | Should -Throw '*excluded*'
    }
    It 'rejects missing runtime files and placeholder credits' -ForEach @(@{Change='Missing'},@{Change='Placeholder'}) {
        if($Change -eq 'Missing') {
            $script:manifest.Files=@($script:manifest.Files | Where-Object Path -ne 'chrome.dll')
            $script:manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $script:bundle 'chromium-package.json')
        } else {
            Set-Content -LiteralPath (Join-Path $script:bundle 'THIRD_PARTY_NOTICES.html') -Value ('Copyright sample credits page '*1500)
            Update-TestBrowserManifest
        }
        {Get-PrimeChromiumPackage -Root $script:bundle} | Should -Throw
    }
    It 'rejects non-AMD64 executables even if their manifest hash matches' {
        $bytes=[IO.File]::ReadAllBytes((Join-Path $script:bundle 'chrome.exe'));$bytes[132]=0x4c;$bytes[133]=0x01
        [IO.File]::WriteAllBytes((Join-Path $script:bundle 'chrome.exe'),$bytes);Update-TestBrowserManifest
        {Get-PrimeChromiumPackage -Root $script:bundle} | Should -Throw '*AMD64*'
    }
    It 'rejects duplicate or traversing manifest paths' -ForEach @(@{Change='Duplicate'},@{Change='Traversal'}) {
        if($Change -eq 'Duplicate') {$script:manifest.Files+= $script:manifest.Files[0]}
        else {$script:manifest.Files[0].Path='../outside.dll'}
        $script:manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $script:bundle 'chromium-package.json')
        {Get-PrimeChromiumPackage -Root $script:bundle} | Should -Throw '*unsafe, duplicate or invalid*'
    }
    It 'rejects included Windows DLLs' {
        Set-Content -LiteralPath (Join-Path $script:bundle 'D3DCompiler_47.dll') -Value 'excluded'
        Update-TestBrowserManifest
        {Get-PrimeChromiumPackage -Root $script:bundle} | Should -Throw '*excluded*dependency*'
    }
    It 'does not launch on the installed Windows host' {
        $script:context.Environment.IsWinPE=$false
        {Start-PrimeChromium -PlatformContext $script:context} | Should -Throw '*active WinPE*'
        Should -Invoke -ModuleName Prime.Browser Invoke-PrimeChromiumProcess -Times 0
    }
    It 'rejects the interactive browser from automatic analytics collection' {
        Import-Module (Join-Path $root 'src/Commands/Prime.Commands.psd1') -Force
        { & (Join-Path $root 'src/Qualification/Invoke-PrimeAnalyticsDump.ps1') -PlatformContext $script:context -PlatformRoot $root -EvidenceDirectory $TestDrive -CommandName tools.browser } |
            Should -Throw '*cannot be included in an analytics dump*'
    }
    It 'uses a unique runtime-only profile and removes it after return' {
        $script:profiles=New-Object 'System.Collections.Generic.List[string]'
        Mock -ModuleName Prime.Browser Invoke-PrimeChromiumProcess {
            $script:profiles.Add($ProfilePath)
            Test-Path -LiteralPath $ProfilePath | Should -BeTrue
            Set-Content -LiteralPath (Join-Path $ProfilePath 'cookies') -Value 'temporary fixture'
            [pscustomobject]@{Id=123;ExitCode=0}
        }
        $result=Start-PrimeChromium -PlatformContext $script:context
        $result.ReturnedToTui | Should -BeTrue
        $result.ProfileCleanupSucceeded | Should -BeTrue
        [void](Start-PrimeChromium -PlatformContext $script:context)
        $script:profiles[0] | Should -Not -Be $script:profiles[1]
        foreach($profile in $script:profiles) {
            $profile.StartsWith($script:runtimeRoot,[StringComparison]::OrdinalIgnoreCase) | Should -BeTrue
            Test-Path -LiteralPath $profile | Should -BeFalse
        }
    }
    It 'fully verifies the package once per session and only re-checks sizes on later launches' {
        [void](Start-PrimeChromium -PlatformContext $script:context)
        Mock -ModuleName Prime.Browser Get-FileHash {
            if($LiteralPath){Microsoft.PowerShell.Utility\Get-FileHash -LiteralPath $LiteralPath -Algorithm SHA256}
            else{Microsoft.PowerShell.Utility\Get-FileHash -Path $Path -Algorithm SHA256}
        }
        [void](Start-PrimeChromium -PlatformContext $script:context)
        Should -Invoke -ModuleName Prime.Browser Get-FileHash -Times 0 -ParameterFilter {
            [IO.Path]::GetFileName($LiteralPath) -eq 'chrome.dll'
        }
        Should -Invoke -ModuleName Prime.Browser Invoke-PrimeChromiumProcess -Times 2
    }
    It 'falls back to full verification when a file changes after the first launch' {
        [void](Start-PrimeChromium -PlatformContext $script:context)
        Add-Content -LiteralPath (Join-Path $script:bundle 'chrome.dll') -Value 'changed'
        {Start-PrimeChromium -PlatformContext $script:context} | Should -Throw '*verification*'
        Should -Invoke -ModuleName Prime.Browser Invoke-PrimeChromiumProcess -Times 1
    }
    It 'creates, finds and launches an explicitly selected saved profile without deleting it' {
        Mock -ModuleName Prime.Browser Get-PrimeBrowserRuntimeDrive {'Q:\'}
        $drive=Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $drive)
        $created=New-PrimeBrowserProfile -Root $drive -FriendlyName 'Tech USB'
        $created.State | Should -Be Available
        $created.FriendlyName | Should -Be 'Tech USB'
        {New-PrimeBrowserProfile -Root $drive -FriendlyName 'Again'} | Should -Throw '*already exists*'
        $script:launched=$null
        Mock -ModuleName Prime.Browser Invoke-PrimeChromiumProcess {
            $script:launched=[pscustomobject]@{Profile=$ProfilePath;Cache=$DiskCacheBytes}
            Set-Content -LiteralPath (Join-Path $ProfilePath 'Bookmarks') -Value 'kept'
            [pscustomobject]@{Id=123;ExitCode=0}
        }
        $result=Start-PrimeChromium -PlatformContext $script:context -ProfileRoot $created.ProfileRoot
        $result.TemporaryProfile | Should -BeFalse
        $result.ProfileName | Should -Be 'Tech USB'
        $script:launched.Profile | Should -Be (Join-Path $created.ProfileRoot 'UserData')
        $script:launched.Cache | Should -Be 256MB
        Test-Path -LiteralPath (Join-Path $created.ProfileRoot 'UserData/Bookmarks') | Should -BeTrue
    }
    It 'completes a bare EvacBrowser folder but never overwrites an existing marker' {
        Mock -ModuleName Prime.Browser Get-PrimeBrowserRuntimeDrive {'Q:\'}
        $drive=Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path (Join-Path $drive 'EvacBrowser'))
        $created=New-PrimeBrowserProfile -Root $drive -FriendlyName 'Bare'
        $created.State | Should -Be Available
        Test-Path -LiteralPath (Join-Path $created.ProfileRoot 'UserData') -PathType Container | Should -BeTrue
        $other=Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path (Join-Path $other 'EvacBrowser'))
        Set-Content -LiteralPath (Join-Path $other 'EvacBrowser/profile.json') -Value '{"SchemaId":"other"}'
        {New-PrimeBrowserProfile -Root $other -FriendlyName 'Nope'} | Should -Throw '*already exists*'
        Get-Content -LiteralPath (Join-Path $other 'EvacBrowser/profile.json') -Raw | Should -Match 'other'
    }
    It 'refuses saved profiles on the temporary runtime drive and unmarked folders' {
        $drive=Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $drive)
        Mock -ModuleName Prime.Browser Get-PrimeBrowserRuntimeDrive {[IO.Path]::GetPathRoot($drive)}
        {New-PrimeBrowserProfile -Root $drive -FriendlyName 'Ram'} | Should -Throw '*runtime drive*'
        Mock -ModuleName Prime.Browser Get-PrimeBrowserRuntimeDrive {'Q:\'}
        $unmarked=Join-Path $drive 'EvacBrowser'
        [void](New-Item -ItemType Directory -Path $unmarked)
        {Start-PrimeChromium -PlatformContext $script:context -ProfileRoot $unmarked} | Should -Throw '*not available*'
        Set-Content -LiteralPath (Join-Path $unmarked 'profile.json') -Value '{"SchemaId":"other"}'
        @(Find-PrimeBrowserProfile -SearchRoot @($drive))[0].State | Should -Be Corrupt
        {Start-PrimeChromium -PlatformContext $script:context -ProfileRoot $unmarked} | Should -Throw '*not available*'
        Should -Invoke -ModuleName Prime.Browser Invoke-PrimeChromiumProcess -Times 0
    }
    It 'reports a native launch failure and still cleans its isolated profile' {
        Mock -ModuleName Prime.Browser Invoke-PrimeChromiumProcess {[pscustomobject]@{Id=123;ExitCode=-1073741515}}
        {Start-PrimeChromium -PlatformContext $script:context} | Should -Throw '*compatibility is not qualified*'
        @(Get-ChildItem -LiteralPath (Join-Path $script:runtimeRoot 'Temp/PrimeChromium') -Directory).Count | Should -Be 0
    }
}

Describe 'Browser native process arguments' {
    BeforeAll { Import-Module (Join-Path $PSScriptRoot '../../src/Browser/Prime.Browser.psd1') -Force }
    It 'keeps sandbox and TLS protections in the actual process arguments' {
        InModuleScope Prime.Browser {
            Mock Start-Process {[pscustomobject]@{Id=123;ExitCode=0}}
            [void](Invoke-PrimeChromiumProcess -Executable 'browser.exe' -ProfilePath 'R:\runtime profile' -WorkingDirectory 'R:\browser')
            Should -Invoke Start-Process -Times 1 -ParameterFilter {
                $Wait -and $PassThru -and $WindowStyle -eq 'Normal' -and
                    '--user-data-dir="R:\runtime profile"' -in $ArgumentList -and
                    '--no-sandbox' -notin $ArgumentList -and '--ignore-certificate-errors' -notin $ArgumentList -and
                    '--incognito' -notin $ArgumentList -and '--disk-cache-size=8388608' -in $ArgumentList -and
                    'about:blank' -in $ArgumentList
            }
        }
    }
    It 'uses the verified software-output flags without reducing sandbox or TLS protection' {
        InModuleScope Prime.Browser {
            Mock Start-Process {[pscustomobject]@{Id=123;ExitCode=0}}
            [void](Invoke-PrimeChromiumProcess -Executable 'browser.exe' -ProfilePath 'R:\profile' -WorkingDirectory 'R:\browser' -WinPeSoftware)
            Should -Invoke Start-Process -Times 1 -ParameterFilter {
                '--use-gl=disabled' -in $ArgumentList -and '--disable-direct-composition' -in $ArgumentList -and
                    '--disable-gpu-compositing' -in $ArgumentList -and '--disable-gpu-process-for-dx12-info-collection' -in $ArgumentList -and
                    '--no-sandbox' -notin $ArgumentList -and '--disable-gpu-sandbox' -notin $ArgumentList -and
                    '--ignore-certificate-errors' -notin $ArgumentList
            }
        }
    }
}

Describe 'Browser legacy profile compatibility' {
    BeforeAll { Import-Module (Join-Path $PSScriptRoot '../../src/Browser/Prime.Browser.psd1') -Force }
    It 'discovers a pre-EVAC RecoveryBrowser profile in place and refuses to create a second profile folder' {
        InModuleScope Prime.Browser -Parameters @{Drive=(Join-Path $TestDrive ([guid]::NewGuid().ToString('N')))} {
            param($Drive)
            Mock Get-PrimeBrowserRuntimeDrive {'Q:'}
            $profileRoot=Join-Path $Drive 'RecoveryBrowser'
            [void][IO.Directory]::CreateDirectory($profileRoot)
            [pscustomobject][ordered]@{
                SchemaId='winpe-recovery.browser-profile';SchemaVersion='1.0';ProfileId=[Guid]::NewGuid().ToString('D')
                FriendlyName='Legacy';CreatedAtUtc=[DateTimeOffset]::UtcNow.ToString('o')
            } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $profileRoot 'profile.json') -Encoding UTF8
            $found=@(Find-PrimeBrowserProfile -SearchRoot @($Drive))
            $found.Count | Should -Be 1
            $found[0].State | Should -Be 'Available'
            $found[0].ProfileRoot | Should -Be $profileRoot
            { New-PrimeBrowserProfile -Root $Drive -FriendlyName 'New' } | Should -Throw '*already exists*'
            (Test-Path -LiteralPath (Join-Path $Drive 'EvacBrowser')) | Should -BeFalse
        }
    }
}

