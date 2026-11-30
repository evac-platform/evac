#Requires -Version 5.1
BeforeDiscovery {
    Import-Module (Join-Path $PSScriptRoot '../../build/Scout.BuilderUpdate.psm1') -Force
}

Describe 'Builder updates' {
    InModuleScope Scout.BuilderUpdate {
        BeforeAll {
            function New-Release($Version = '1.1.4') {
                [pscustomobject]@{
                    tag_name = "builder-v$Version"; draft = $false; prerelease = $false
                    assets = @([pscustomobject]@{
                        name = "EVAC-Builder-$Version-x64.msi"
                        browser_download_url = "https://github.com/evac-platform/evac/releases/download/builder-v$Version/EVAC-Builder-$Version-x64.msi"
                        digest = 'sha256:' + ('a' * 64)
                    })
                }
            }
        }

        It 'selects the newest stable Builder version numerically and ignores other products' {
            Mock Invoke-ScoutBuilderReleaseRequest {
                $old = New-Release '1.1.9'
                $new = New-Release '1.1.10'
                $preview = New-Release '2.0.0'; $preview.prerelease = $true
                $draft = New-Release '3.0.0'; $draft.draft = $true
                $other = New-Release '4.0.0'; $other.tag_name = 'scout-v4.0.0'
                @($old, $new, $preview, $draft, $other)
            }
            $result = Get-ScoutBuilderUpdate -CurrentVersion '1.1.3'
            $result.UpdateAvailable | Should -BeTrue
            $result.LatestVersion | Should -Be '1.1.10'
            $result.Update.Sha256 | Should -Be ('a' * 64)
        }

        It 'never offers the current version or a downgrade' {
            Mock Invoke-ScoutBuilderReleaseRequest { New-Release }
            foreach ($version in @('1.1.4', '1.1.5', '2.0.0')) {
                $result = Get-ScoutBuilderUpdate -CurrentVersion $version
                $result.UpdateAvailable | Should -BeFalse
                $result.Update | Should -BeNullOrEmpty
            }
        }

        It 'prefers the unified setup EXE when the official release includes one' {
            Mock Invoke-ScoutBuilderReleaseRequest {
                $r=New-Release '1.1.6'
                $r.assets+= [pscustomobject]@{name='EVAC-Builder-Setup-1.1.6-x64.exe';browser_download_url='https://github.com/evac-platform/evac/releases/download/builder-v1.1.6/EVAC-Builder-Setup-1.1.6-x64.exe';digest=('sha256:'+('c'*64))}
                $r
            }
            $update=Get-ScoutBuilderUpdate -CurrentVersion '1.1.5'
            $update.Update.FileName|Should -Be 'EVAC-Builder-Setup-1.1.6-x64.exe'
            $update.Update.Sha256|Should -Be ('c'*64)
        }

        It 'reports offline and rate-limit errors without claiming to be up to date' {
            Mock Invoke-ScoutBuilderReleaseRequest { throw 'GitHub is unavailable (403).' }
            { Get-ScoutBuilderUpdate -CurrentVersion '1.1.3' } | Should -Throw '*403*'
        }

        It 'rejects a substituted download URL or an unverifiable release' {
            Mock Invoke-ScoutBuilderReleaseRequest { $r = New-Release; $r.assets[0].browser_download_url = 'https://example.org/update.msi'; $r }
            { Get-ScoutBuilderUpdate -CurrentVersion '1.1.3' } | Should -Throw '*official x64 MSI*'
            Mock Invoke-ScoutBuilderReleaseRequest { $r = New-Release; $r.assets[0].digest = ''; $r }
            { Get-ScoutBuilderUpdate -CurrentVersion '1.1.3' } | Should -Throw '*cannot be verified*'
        }

        It 'refuses a broken newest release rather than quietly selecting an older one' {
            Mock Invoke-ScoutBuilderReleaseRequest { $r = New-Release '1.1.5'; $r.assets = @(); @((New-Release), $r) }
            { Get-ScoutBuilderUpdate -CurrentVersion '1.1.3' } | Should -Throw '*1.1.5*'
        }

        It 'downloads only the requested stable release and publishes it after hashing' {
            Mock Invoke-ScoutBuilderReleaseRequest { New-Release }
            Mock Invoke-WebRequest { Set-Content -LiteralPath $OutFile -Value 'test MSI' }
            Mock Get-FileHash { [pscustomobject]@{ Hash = ('a' * 64) } }
            $result = Save-ScoutBuilderUpdate -CurrentVersion '1.1.3' -Version '1.1.4' -DownloadRoot $TestDrive
            $result.Path | Should -Exist
            $result.Path | Should -BeLike '*EVAC-Builder-1.1.4-x64.msi'
            Should -Invoke Invoke-ScoutBuilderReleaseRequest -Times 1 -Exactly -ParameterFilter { $Uri -eq 'https://api.github.com/repos/evac-platform/evac/releases/tags/builder-v1.1.4' }
            Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $Uri -eq 'https://github.com/evac-platform/evac/releases/download/builder-v1.1.4/EVAC-Builder-1.1.4-x64.msi' -and $TimeoutSec -eq 180 }
        }

        It 'cleans up a failed or corrupted download without producing an installer' {
            $downloadRoot = Join-Path $TestDrive 'corrupt-downloads'
            Mock Invoke-ScoutBuilderReleaseRequest { New-Release }
            Mock Invoke-WebRequest { Set-Content -LiteralPath $OutFile -Value 'bad MSI' }
            Mock Get-FileHash { [pscustomobject]@{ Hash = ('b' * 64) } }
            { Save-ScoutBuilderUpdate -CurrentVersion '1.1.3' -Version '1.1.4' -DownloadRoot $downloadRoot } | Should -Throw '*SHA-256*'
            @(Get-ChildItem $downloadRoot -Recurse -File).Count | Should -Be 0
            Mock Invoke-WebRequest { Set-Content -LiteralPath $OutFile -Value 'partial'; throw 'Connection lost.' }
            { Save-ScoutBuilderUpdate -CurrentVersion '1.1.3' -Version '1.1.4' -DownloadRoot $downloadRoot } | Should -Throw '*Connection lost*'
            @(Get-ChildItem $downloadRoot -Recurse -File).Count | Should -Be 0
        }

        It 'rejects downgrades and releases that became drafts or changed identity' {
            Mock Invoke-ScoutBuilderReleaseRequest { New-Release }
            { Save-ScoutBuilderUpdate -CurrentVersion '1.1.4' -Version '1.1.4' -DownloadRoot $TestDrive } | Should -Throw '*newer*'
            Mock Invoke-ScoutBuilderReleaseRequest { $r = New-Release; $r.draft = $true; $r }
            { Save-ScoutBuilderUpdate -CurrentVersion '1.1.3' -Version '1.1.4' -DownloadRoot $TestDrive } | Should -Throw '*no longer available*'
            Mock Invoke-ScoutBuilderReleaseRequest { New-Release '1.1.5' }
            { Save-ScoutBuilderUpdate -CurrentVersion '1.1.3' -Version '1.1.4' -DownloadRoot $TestDrive } | Should -Throw '*no longer available*'
        }

        It 'rehashes before launching interactive MSI and never starts a modified file' {
            $envBefore = $env:SystemRoot
            try {
                $env:SystemRoot = $TestDrive
                $path = Join-Path $TestDrive 'EVAC-Builder-1.1.4-x64.msi'
                Set-Content $path 'MSI'
                Mock Get-FileHash { [pscustomobject]@{ Hash = ('a' * 64) } }
                Mock Start-Process { [pscustomobject]@{ Id = 123 } }
                [void](Start-ScoutBuilderUpdateInstaller -Path $path -Sha256 ('a' * 64))
                Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { $FilePath -like '*msiexec.exe' -and $ArgumentList[0] -eq '/i' -and $ArgumentList[1] -match '^".+EVAC-Builder-1\.1\.4-x64\.msi"$' }
                Mock Get-FileHash { [pscustomobject]@{ Hash = ('b' * 64) } }
                { Start-ScoutBuilderUpdateInstaller -Path $path -Sha256 ('a' * 64) } | Should -Throw '*changed after verification*'
                Should -Invoke Start-Process -Times 1 -Exactly
            }
            finally { $env:SystemRoot = $envBefore }
        }

        It 'propagates an installer launch error so Builder can remain open' {
            Mock Get-FileHash { [pscustomobject]@{ Hash = ('a' * 64) } }
            Mock Start-Process { throw 'Installer could not start.' }
            $envBefore = $env:SystemRoot
            try {
                $env:SystemRoot = $TestDrive
                { Start-ScoutBuilderUpdateInstaller -Path (Join-Path $TestDrive 'EVAC-Builder-1.1.4-x64.msi') -Sha256 ('a' * 64) } | Should -Throw '*could not start*'
            }
            finally { $env:SystemRoot = $envBefore }
        }
    }
}
