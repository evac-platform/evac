#Requires -Version 5.1
Describe 'Release script sets' {
    BeforeAll {
        $root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
        Remove-Module Scout.ScriptSetUpdate -Force -ErrorAction SilentlyContinue
        Import-Module (Join-Path $root 'build/Scout.ScriptSetUpdate.psm1') -Force
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        function New-ScriptFixture {
            param($Version = '1.2.1', $Minimum = '1.2.0')
            $directory = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            foreach ($part in @('launcher', 'build')) { [void][IO.Directory]::CreateDirectory((Join-Path $directory $part)) }
            Set-Content (Join-Path $directory 'launcher/config.psd1') ("@{Platform=@{Version='" + $Version + "'}}")
            Set-Content (Join-Path $directory 'build/ScriptSet.psd1') ("@{MinimumBuilderVersion='" + $Minimum + "'}")
            Set-Content (Join-Path $directory 'build/Invoke-ScoutBuild.ps1') '# fixture'
            Set-Content (Join-Path $directory 'build/Scout.BuildValidation.psm1') '# fixture'
            Set-Content (Join-Path $directory 'LICENSE') 'fixture license'
            $files = @(Get-ChildItem $directory -File -Recurse | ForEach-Object {
                [pscustomobject]@{ Path = $_.FullName.Substring($directory.Length + 1).Replace('\', '/'); SizeBytes = $_.Length; Sha256 = (Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant() }
            })
            $manifest = [pscustomobject]@{ SchemaVersion = 1; Version = $Version; MinimumBuilderVersion = $Minimum; SourceCommit = ('a' * 40); Files = $files }
            $manifest | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $directory 'script-set.json')
            $archive = $directory + '.zip'
            $zip = [IO.Compression.ZipFile]::Open($archive, 'Create')
            try {
                foreach ($file in @(Get-ChildItem $directory -File -Recurse)) {
                    $relative = $file.FullName.Substring($directory.Length + 1).Replace('\', '/')
                    [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $file.FullName, $relative)
                }
            }
            finally { $zip.Dispose() }
            [pscustomobject]@{ Directory = $directory; Archive = $archive; Manifest = $manifest; Release = [pscustomobject]@{ Version = $Version; Sha256 = (Get-FileHash $archive -Algorithm SHA256).Hash.ToLowerInvariant() } }
        }
        function New-ScriptRelease($Version = '1.2.1') {
            $name = "EVAC-Scripts-$Version.zip"
            [pscustomobject]@{ tag_name = "scout-v$Version"; draft = $false; prerelease = $false; assets = @([pscustomobject]@{ name = $name; browser_download_url = "https://github.com/evac-platform/evac/releases/download/scout-v$Version/$name"; digest = ('sha256:' + ('a' * 64)) }) }
        }
    }

    It 'compares numeric components including four-part revisions' {
        (ConvertTo-ScoutScriptVersion '1.2.10') -gt (ConvertTo-ScoutScriptVersion '1.2.9') | Should -BeTrue
        (ConvertTo-ScoutScriptVersion '1.2.1') | Should -Be (ConvertTo-ScoutScriptVersion '1.2.1.0')
        (ConvertTo-ScoutScriptVersion '1.2.1.1') -gt (ConvertTo-ScoutScriptVersion '1.2.1') | Should -BeTrue
        { ConvertTo-ScoutScriptVersion '1.2.1-beta' } | Should -Throw
        { ConvertTo-ScoutScriptVersion '1.2.1.1' -Builder } | Should -Throw
    }

    It 'rejects an update requiring a newer Builder' {
        $fixture = New-ScriptFixture -Minimum '1.3.0'
        Test-ScoutScriptBuilderCompatibility $fixture.Manifest '1.2.9' | Should -BeFalse
        Test-ScoutScriptBuilderCompatibility $fixture.Manifest '1.3.0' | Should -BeTrue
    }

    It 'accepts only the exact published stable release asset and digest' {
        $release = New-ScriptRelease
        (ConvertTo-ScoutScriptRelease $release).Version | Should -Be '1.2.1'
        $release.prerelease = $true
        ConvertTo-ScoutScriptRelease $release | Should -BeNullOrEmpty
        $release.prerelease = $false; $release.draft = $true
        ConvertTo-ScoutScriptRelease $release | Should -BeNullOrEmpty
        $release.draft = $false; $release.assets[0].browser_download_url = 'https://example.invalid/scripts.zip'
        { ConvertTo-ScoutScriptRelease $release } | Should -Throw
        $release = New-ScriptRelease; $release.assets[0].digest = ''
        { ConvertTo-ScoutScriptRelease $release } | Should -Throw '*digest*'
    }

    It 'lists releases rather than latest and downloads no equal or older version' {
        Mock Invoke-ScoutScriptReleaseRequest -ModuleName Scout.ScriptSetUpdate {
            @([pscustomobject]@{tag_name='builder-v9.9.9'; draft=$false; prerelease=$false},
              [pscustomobject]@{tag_name='scout-v1.2.1'; draft=$false; prerelease=$false})
        }
        Get-ScoutScriptUpdate '1.2.1' | Should -BeNullOrEmpty
        Should -Invoke Invoke-ScoutScriptReleaseRequest -ModuleName Scout.ScriptSetUpdate -Exactly 1 -ParameterFilter { $Uri -like '*releases?per_page=100&page=1' }
    }

    It 'discovers a newer stable release from a WinPS non-enumerated REST array' {
        Mock Invoke-RestMethod -ModuleName Scout.ScriptSetUpdate {
            $asset = [pscustomobject]@{ name='EVAC-Scripts-1.2.1.zip'; browser_download_url='https://github.com/evac-platform/evac/releases/download/scout-v1.2.1/EVAC-Scripts-1.2.1.zip'; digest=('sha256:' + ('a' * 64)) }
            Write-Output -NoEnumerate @(
                [pscustomobject]@{tag_name='builder-v9.9.9'; draft=$false; prerelease=$false},
                [pscustomobject]@{tag_name='scout-v9.9.9'; draft=$true; prerelease=$false},
                [pscustomobject]@{tag_name='scout-v1.2.1'; draft=$false; prerelease=$false; assets=@($asset)}
            )
        }
        $update = Get-ScoutScriptUpdate '1.2.0'
        $update.Version | Should -Be '1.2.1'
        $update.Sha256 | Should -Be ('a' * 64)
        Should -Invoke Invoke-RestMethod -ModuleName Scout.ScriptSetUpdate -Exactly 1
    }

    It 'paginates a full non-enumerated REST array before choosing the update' {
        Mock Invoke-RestMethod -ModuleName Scout.ScriptSetUpdate {
            if ($Uri -like '*page=1') {
                Write-Output -NoEnumerate @(1..100 | ForEach-Object { [pscustomobject]@{tag_name='builder-v9.9.9'; draft=$false; prerelease=$false} })
            }
            else {
                $asset = [pscustomobject]@{ name='EVAC-Scripts-1.2.1.zip'; browser_download_url='https://github.com/evac-platform/evac/releases/download/scout-v1.2.1/EVAC-Scripts-1.2.1.zip'; digest=('sha256:' + ('a' * 64)) }
                Write-Output -NoEnumerate @([pscustomobject]@{tag_name='scout-v1.2.1'; draft=$false; prerelease=$false; assets=@($asset)})
            }
        }
        (Get-ScoutScriptUpdate '1.2.0').Version | Should -Be '1.2.1'
        Should -Invoke Invoke-RestMethod -ModuleName Scout.ScriptSetUpdate -Exactly 2
    }

    It 'rejects an archive digest mismatch before manifest parsing or extraction' {
        $fixture = New-ScriptFixture
        $fixture.Release.Sha256 = 'b' * 64
        { Expand-ScoutScriptArchive $fixture.Archive $fixture.Release (Join-Path $TestDrive 'rejected') } | Should -Throw '*SHA-256 mismatch*'
        Test-Path (Join-Path $TestDrive 'rejected') | Should -BeFalse
    }

    It 'verifies every extracted file and rejects later file changes' {
        $fixture = New-ScriptFixture
        $destination = Join-Path $TestDrive 'verified'
        (Expand-ScoutScriptArchive $fixture.Archive $fixture.Release $destination).Version | Should -Be '1.2.1'
        Set-Content (Join-Path $destination 'LICENSE') 'tampered'
        { Test-ScoutScriptDirectory $destination '1.2.1' } | Should -Throw '*verification*'
    }

    It 'rejects traversal and Builder shell paths' {
        foreach ($path in @('../shell.ps1', '/absolute', 'src/../../shell.ps1', 'src/x:stream', 'src/CON.ps1', 'src/name.', 'build/Start-EvacBuilder.ps1', 'build/BuilderVersion.psd1', 'broker/Client/script.ps1', 'installer/script.ps1')) {
            Test-ScoutScriptPayloadPath $path | Should -BeFalse
        }
        Test-ScoutScriptPayloadPath 'src/Core/Prime.Core.psm1' | Should -BeTrue
    }

    It 'rejects unmanifested ZIP content' {
        $fixture = New-ScriptFixture
        $zip = [IO.Compression.ZipFile]::Open($fixture.Archive, 'Update')
        try { [void]$zip.CreateEntry('build/Start-EvacBuilder.ps1') } finally { $zip.Dispose() }
        $fixture.Release.Sha256 = (Get-FileHash $fixture.Archive -Algorithm SHA256).Hash.ToLowerInvariant()
        { Get-ScoutScriptArchiveManifest $fixture.Archive $fixture.Release } | Should -Throw '*contents differ*'
    }

    It 'pins migration paths against concurrent writes and renames on Windows' -Skip:($env:OS -ne 'Windows_NT') {
        $path = Join-Path $TestDrive 'migration-custody'
        [void][IO.Directory]::CreateDirectory($path)
        $handle = Open-ScoutScriptMigrationHandle $path
        try {
            { [IO.Directory]::Move($path, ($path + '-moved')) } | Should -Throw
            $acl = Get-Acl $path
            $acl.SetAccessRuleProtection($true, $true)
            [Evac.ScriptStoreCustody]::SetDacl($handle, $acl.GetSecurityDescriptorBinaryForm())
            (Get-Acl $path).AreAccessRulesProtected | Should -BeTrue
            $child = [Evac.ScriptStoreCustody]::Child($handle, 'child', $acl.GetSecurityDescriptorBinaryForm())
            try {
                $security = New-Object Security.AccessControl.DirectorySecurity
                $security.SetSecurityDescriptorBinaryForm([Evac.ScriptStoreCustody]::ReadSecurity($child))
                $security.AreAccessRulesProtected | Should -BeTrue
                { [IO.Directory]::Move((Join-Path $path 'child'), (Join-Path $path 'renamed')) } | Should -Throw
                { [Evac.ScriptStoreCustody]::Child($handle, '../outside', $null) } | Should -Throw
            }
            finally { $child.Dispose() }
            $target = Join-Path $TestDrive 'junction-target'
            [void][IO.Directory]::CreateDirectory($target)
            [void](New-Item -ItemType Junction -Path (Join-Path $path 'redirect') -Target $target)
            { [Evac.ScriptStoreCustody]::Child($handle, 'redirect', $null) } | Should -Throw
        }
        finally { $handle.Dispose() }
        { [IO.Directory]::Move($path, ($path + '-moved')) } | Should -Not -Throw
    }

    It 'reports the usable local version from an offline check worker' -Skip:($env:OS -ne 'Windows_NT') {
        $shell = Join-Path $TestDrive 'offline-shell'
        [void][IO.Directory]::CreateDirectory((Join-Path $shell 'build'))
        [void][IO.Directory]::CreateDirectory((Join-Path $shell 'launcher'))
        foreach ($file in @('Invoke-ScoutScriptSetUpdate.ps1', 'Scout.BuilderModel.psm1')) {
            Copy-Item (Join-Path $root ('build/' + $file)) (Join-Path $shell 'build')
        }
        Set-Content (Join-Path $shell 'build/BuilderVersion.psd1') "@{Version='1.2.0'}"
        Set-Content (Join-Path $shell 'launcher/config.psd1') "@{Platform=@{Version='1.2.1'}}"
        $isolatedStore = (Join-Path $TestDrive 'nonexistent-offline-store').Replace("'", "''")
        $module = Get-Content (Join-Path $root 'build/Scout.ScriptSetUpdate.psm1') -Raw
        $module += "`nfunction Get-ScoutScriptStoreRoot { '$isolatedStore' }`nfunction Invoke-ScoutScriptReleaseRequest { param(`$Uri) throw 'offline fixture' }`nExport-ModuleMember -Function *-ScoutScript*`n"
        Set-Content (Join-Path $shell 'build/Scout.ScriptSetUpdate.psm1') $module
        $result = & (Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe') -NoProfile -File (Join-Path $shell 'build/Invoke-ScoutScriptSetUpdate.ps1') -Action Check | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $result.Status | Should -Be 'Unavailable'
        $result.Version | Should -Be '1.2.1'
        $result.Message | Should -Match 'Using scripts 1.2.1'
    }

    Context 'local selection and interrupted commits' {
        BeforeEach {
            $fixture = New-ScriptFixture
            $store = Join-Path $TestDrive ('store-' + [guid]::NewGuid().ToString('N'))
            $sets = Join-Path $store 'sets'; [void][IO.Directory]::CreateDirectory($sets)
            $record = [pscustomobject]@{ Version = '1.2.1'; Directory = ('1.2.1-' + ('a' * 64)); ManifestSha256 = (Get-FileHash (Join-Path $fixture.Directory 'script-set.json') -Algorithm SHA256).Hash.ToLowerInvariant() }
            Move-Item $fixture.Directory (Join-Path $sets $record.Directory)
            $baseline = Join-Path $TestDrive ('baseline-' + [guid]::NewGuid().ToString('N'))
            [void][IO.Directory]::CreateDirectory((Join-Path $baseline 'launcher'))
            Set-Content (Join-Path $baseline 'launcher/config.psd1') "@{Platform=@{Version='1.2.0'}}"
            Mock Get-ScoutScriptStoreRoot -ModuleName Scout.ScriptSetUpdate { $store }.GetNewClosure()
            Mock Assert-ScoutScriptStoreAcl -ModuleName Scout.ScriptSetUpdate {}
        }

        It 'uses the previous set when the current directory was interrupted or corrupted' {
            $bad = [pscustomobject]@{ Version='1.2.2'; Directory=('1.2.2-' + ('b' * 64)); ManifestSha256=('b' * 64) }
            Write-ScoutScriptState $store ([pscustomobject]@{SchemaVersion=1; Current=$bad; Previous=$record})
            (Resolve-ScoutScriptSet $baseline '1.2.0').Version | Should -Be '1.2.1'
        }

        It 'recovers the backup after a corrupted state and ignores staged directories' {
            Write-ScoutScriptState $store ([pscustomobject]@{SchemaVersion=1; Current=$record; Previous=$null})
            Write-ScoutScriptState $store ([pscustomobject]@{SchemaVersion=1; Current=$record; Previous=$null})
            Set-Content (Join-Path $store 'state.json') '{interrupted'
            (Resolve-ScoutScriptSet $baseline '1.2.0').Version | Should -Be '1.2.1'
            Remove-Item (Join-Path $store 'state.previous.json')
            (Resolve-ScoutScriptSet $baseline '1.2.0').Source | Should -Be 'InstalledBaseline'
            Remove-Item (Join-Path $store 'state.json')
            Mock Assert-ScoutScriptStoreAcl -ModuleName Scout.ScriptSetUpdate { throw 'Cache has not been created yet.' } -ParameterFilter { $Path -like '*leases' }
            (Resolve-ScoutScriptSet $baseline '1.2.0').Warning | Should -BeNullOrEmpty
        }

        It 'keeps the verified local set usable when GitHub is offline' {
            Write-ScoutScriptState $store ([pscustomobject]@{SchemaVersion=1; Current=$record; Previous=$null})
            Mock Invoke-ScoutScriptReleaseRequest -ModuleName Scout.ScriptSetUpdate { throw 'offline fixture' }
            { Get-ScoutScriptUpdate '1.2.1' } | Should -Throw '*offline fixture*'
            (Resolve-ScoutScriptSet $baseline '1.2.0').Version | Should -Be '1.2.1'
            Should -Invoke Invoke-ScoutScriptReleaseRequest -ModuleName Scout.ScriptSetUpdate -Exactly 1
        }

        It 'falls back to the installed baseline if script-store permissions are unsafe' {
            Mock Assert-ScoutScriptStoreAcl -ModuleName Scout.ScriptSetUpdate { throw 'unsafe ACL' }
            $selected = Resolve-ScoutScriptSet $baseline '1.2.0'
            $selected.Source | Should -Be 'InstalledBaseline'
            $selected.Warning | Should -Match 'unsafe ACL'
        }

        It 'applies a complete set atomically and refuses pruning a leased previous set' {
            [void][IO.Directory]::CreateDirectory((Join-Path $baseline 'build'))
            Set-Content (Join-Path $baseline 'build/BuilderVersion.psd1') "@{Version='1.2.0'}"
            [void][IO.Directory]::CreateDirectory((Join-Path $store 'leases'))
            $oldLeasePath = Join-Path (Join-Path $store 'leases') ($record.Directory + '.lock')
            [IO.File]::WriteAllText($oldLeasePath, '')
            Write-ScoutScriptState $store ([pscustomobject]@{SchemaVersion=1;Current=$record;Previous=$null})
            Mock Initialize-ScoutScriptStore -ModuleName Scout.ScriptSetUpdate ({ $store }.GetNewClosure())
            Mock Set-ScoutScriptProtectedAcl -ModuleName Scout.ScriptSetUpdate {}
            $activeLease = [IO.File]::Open($oldLeasePath, 'Open', 'Read', 'Read')
            try {
                foreach ($version in @('1.2.2', '1.2.3')) {
                    $update = New-ScriptFixture -Version $version
                    $official = New-ScriptRelease $version
                    $official.assets[0].digest = 'sha256:' + $update.Release.Sha256
                    Mock Invoke-ScoutScriptReleaseRequest -ModuleName Scout.ScriptSetUpdate ({ $official }.GetNewClosure())
                    Mock Save-ScoutScriptArchive -ModuleName Scout.ScriptSetUpdate ({ param($Release, $Path) Copy-Item $update.Archive $Path }.GetNewClosure())
                    if ($version -eq '1.2.2') {
                        (Install-ScoutScriptSet $version $baseline).Version | Should -Be '1.2.2'
                        (Get-ScoutScriptState $store).Previous.Version | Should -Be '1.2.1'
                        # Simulate the directory publication succeeding while
                        # activation was interrupted. Startup stays on 1.2.1;
                        # a newly approved retry must safely reuse verified 1.2.2.
                        Write-ScoutScriptState $store ([pscustomobject]@{SchemaVersion=1;Current=$record;Previous=$null})
                        (Resolve-ScoutScriptSet $baseline '1.2.0').Version | Should -Be '1.2.1'
                        (Install-ScoutScriptSet $version $baseline).Version | Should -Be '1.2.2'
                    }
                    else {
                        { Install-ScoutScriptSet $version $baseline } | Should -Throw
                        (Get-ScoutScriptState $store).Current.Version | Should -Be '1.2.2'
                        (Resolve-ScoutScriptSet $baseline '1.2.0').Version | Should -Be '1.2.2'
                        @(Get-ChildItem $sets -Directory).Count | Should -Be 2
                    }
                }
            }
            finally { $activeLease.Dispose() }
        }
    }
}
