#Requires -Version 5.1

Describe 'Scout.BuilderModel' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'build/Scout.BuilderModel.psm1') -Force
        $script:wim = Join-Path $TestDrive 'winpe.wim'
        Set-Content -LiteralPath $script:wim -Value 'x'
        $script:out = Join-Path $TestDrive 'out'
        function New-Usb {
            param ($FileSystem = 'FAT32', $Letter = 'E', [bool]$Removable = $true, [bool]$System = $false)
            [pscustomobject]@{
                IsRemovableUsb = $Removable; IsSystemOrBoot = $System
                FileSystem = $FileSystem; DriveLetter = $Letter; Model = 'Test stick'
            }
        }
    }

    It 'uses the configured three- or four-part version without a date suffix' {
        $platform=Join-Path $TestDrive 'version-platform'
        [void][IO.Directory]::CreateDirectory((Join-Path $platform 'launcher'))
        foreach($version in @('1.1.1','1.1.1.2')) {
            [IO.File]::WriteAllText((Join-Path $platform 'launcher/config.psd1'),("@{Platform=@{Version='"+$version+"'}}"))
            Get-ScoutBuilderDefaultBaseName -PlatformRoot $platform | Should -Be ('EVAC-Scout-'+$version)
        }
    }

    Context 'Get-ScoutBuilderVersion' {
        BeforeAll {
            $script:builderPlatform=Join-Path $TestDrive 'builder-version-platform'
            [void][IO.Directory]::CreateDirectory((Join-Path $script:builderPlatform 'build'))
            [void][IO.Directory]::CreateDirectory((Join-Path $script:builderPlatform 'launcher'))
            [IO.File]::WriteAllText((Join-Path $script:builderPlatform 'launcher/config.psd1'),"@{Platform=@{Version='9.9.9'}}")
        }

        It 'reads build/BuilderVersion.psd1 and ignores Platform.Version' {
            [IO.File]::WriteAllText((Join-Path $script:builderPlatform 'build/BuilderVersion.psd1'),"@{Version='1.2.3'}")
            Get-ScoutBuilderVersion -PlatformRoot $script:builderPlatform | Should -Be '1.2.3'
        }

        It 'rejects versions that are not exactly three numeric parts' {
            foreach($bad in @('1.2','1.2.0.1','1.2.0-beta','')) {
                [IO.File]::WriteAllText((Join-Path $script:builderPlatform 'build/BuilderVersion.psd1'),("@{Version='"+$bad+"'}"))
                { Get-ScoutBuilderVersion -PlatformRoot $script:builderPlatform } | Should -Throw
            }
        }

        It 'fails clearly when the version file is missing' {
            $empty=Join-Path $TestDrive 'no-builder-version'
            [void][IO.Directory]::CreateDirectory($empty)
            { Get-ScoutBuilderVersion -PlatformRoot $empty } | Should -Throw '*Builder version file not found*'
        }

        It 'has a valid version in the repository' {
            Get-ScoutBuilderVersion -PlatformRoot $root | Should -Match '^\d+\.\d+\.\d+$'
        }
    }

    Context 'USB candidate inventory' -Skip:($env:OS -ne 'Windows_NT') {
        BeforeEach {
            Mock -ModuleName Scout.BuilderModel Get-Disk {
                [pscustomobject]@{Number=0;BusType='SATA';FriendlyName='Internal';Size=32GB;IsSystem=$true;IsBoot=$true}
                [pscustomobject]@{Number=8;BusType='USB';FriendlyName='USB fixture';Size=32GB;IsSystem=$false;IsBoot=$false}
            }
            Mock -ModuleName Scout.BuilderModel Get-Partition { [pscustomobject]@{ DriveLetter='E' } }
            Mock -ModuleName Scout.BuilderModel Get-Volume { [pscustomobject]@{ FileSystemLabel='Rescue';FileSystem='FAT32' } }
        }

        It 'returns a flat list with exactly one candidate' {
            $rows = @(Get-ScoutBuilderUsbCandidate)
            $rows.Count | Should -Be 1
            $rows[0].DriveLetter | Should -Be 'E'
            $rows[0].DiskNumber | Should -Be 8
            $rows[0].Display | Should -Match 'USB fixture'
            Should -Invoke -ModuleName Scout.BuilderModel Get-Partition -Exactly -Times 1 -ParameterFilter { $DiskNumber -eq 8 }
        }

        It 'keeps multiple USB volumes as separately selectable rows' {
            Mock -ModuleName Scout.BuilderModel Get-Partition {
                [pscustomobject]@{ DriveLetter='E' }
                [pscustomobject]@{ DriveLetter='F' }
            }
            $rows = @(Get-ScoutBuilderUsbCandidate)
            $rows.Count | Should -Be 2
            $rows[0].DriveLetter | Should -Be 'E'
            $rows[1].DriveLetter | Should -Be 'F'
        }

        It 'returns no placeholder row when no eligible USB volumes are present' {
            Mock -ModuleName Scout.BuilderModel Get-Volume {}
            @(Get-ScoutBuilderUsbCandidate).Count | Should -Be 0
        }
    }

    Context 'Test-ScoutBuilderRequest' {
        It 'accepts a complete request' {
            $r = Test-ScoutBuilderRequest -SourceWim $script:wim -OutputFolder $script:out -BaseName 'EVAC-Scout-1'
            $r.IsValid | Should -BeTrue
            $r.Problems.Count | Should -Be 0
        }

        It 'reports each missing or bad field in plain language' {
            $r = Test-ScoutBuilderRequest -SourceWim '' -OutputFolder '' -BaseName 'bad name!'
            $r.IsValid | Should -BeFalse
            $r.Problems.Count | Should -Be 3
        }

        It 'rejects a missing source image and a non-wim file' {
            (Test-ScoutBuilderRequest -SourceWim (Join-Path $TestDrive 'nope.wim') -OutputFolder $script:out -BaseName 'a').IsValid | Should -BeFalse
            $txt = Join-Path $TestDrive 'a.txt'
            Set-Content -LiteralPath $txt -Value 'x'
            (Test-ScoutBuilderRequest -SourceWim $txt -OutputFolder $script:out -BaseName 'a').IsValid | Should -BeFalse
        }

        It 'rejects path characters in the name' {
            foreach ($name in @('..\x', 'a/b', '-lead', '')) {
                (Test-ScoutBuilderRequest -SourceWim $script:wim -OutputFolder $script:out -BaseName $name).IsValid | Should -BeFalse
            }
        }

        It 'rejects optional folders that do not exist' {
            $r = Test-ScoutBuilderRequest -SourceWim $script:wim -OutputFolder $script:out -BaseName 'a' `
                -ChromiumRoot (Join-Path $TestDrive 'missing') -WlanRoot (Join-Path $TestDrive 'missing2')
            $r.Problems.Count | Should -Be 2
        }
    }

    Context 'ConvertTo-ScoutBuildArgumentList' {
        It 'plans only for review: no -ConfirmBuild and no -WhatIf' {
            $a = ConvertTo-ScoutBuildArgumentList -BuildScriptPath 'C:\b\Invoke-ScoutBuild.ps1' -SourceWim 'C:\w\winpe.wim' `
                -OutputFolder 'C:\o' -BaseName 'n' -Review
            $a | Should -Not -Contain '-WhatIf'
            $a | Should -Not -Contain '-ConfirmBuild'
        }

        It 'confirms a real build and requests the ISO and replacement only when asked' {
            $a = ConvertTo-ScoutBuildArgumentList -BuildScriptPath 'C:\b\i.ps1' -SourceWim 'C:\w\winpe.wim' `
                -OutputFolder 'C:\o' -BaseName 'n' -CreateIso $true
            $a | Should -Contain '-ConfirmBuild'
            $a | Should -Contain '-IncludeIso'
            $a | Should -Not -Contain '-AllowOutputReplacement'
            $a[($a.IndexOf('-OutputIso') + 1)] | Should -Be ([System.IO.Path]::Combine('C:\o', 'n.iso'))
            $a[($a.IndexOf('-OutputWim') + 1)] | Should -Be ([System.IO.Path]::Combine('C:\o', 'n.wim'))
        }

        It 'omits ISO arguments for a WIM-only build and passes optional roots' {
            $a = ConvertTo-ScoutBuildArgumentList -BuildScriptPath 'C:\b\i.ps1' -SourceWim 'C:\w\winpe.wim' `
                -OutputFolder 'C:\o' -BaseName 'n' -CreateIso $false -ChromiumRoot 'C:\c' -WlanRoot 'C:\l' -ReplaceExisting
            $a | Should -Not -Contain '-IncludeIso'
            $a | Should -Not -Contain '-OutputIso'
            $a[($a.IndexOf('-ChromiumRoot') + 1)] | Should -Be 'C:\c'
            $a[($a.IndexOf('-WlanRoot') + 1)] | Should -Be 'C:\l'
            $a | Should -Contain '-AllowOutputReplacement'
        }
    }

    Context 'ConvertTo-ScoutProcessArgumentString' {
        It 'quotes arguments containing spaces and leaves plain ones alone' {
            ConvertTo-ScoutProcessArgumentString -Argument @('-File', 'C:\My Dir\a.ps1', 'x') |
                Should -Be '-File "C:\My Dir\a.ps1" x'
        }

        It 'does not let a trailing backslash escape the closing quote' {
            ConvertTo-ScoutProcessArgumentString -Argument @('C:\My Dir\') | Should -Be '"C:\My Dir\\"'
        }
    }

    Context 'Test-ScoutBuilderUsbTarget' {
        It 'allows a removable FAT32 stick with a letter' {
            (Test-ScoutBuilderUsbTarget -Candidate (New-Usb)).Allowed | Should -BeTrue
        }

        It 'refuses non-FAT32, system, non-removable and letterless volumes' {
            (Test-ScoutBuilderUsbTarget -Candidate (New-Usb -FileSystem 'NTFS')).Allowed | Should -BeFalse
            (Test-ScoutBuilderUsbTarget -Candidate (New-Usb -System $true)).Allowed | Should -BeFalse
            (Test-ScoutBuilderUsbTarget -Candidate (New-Usb -Removable $false)).Allowed | Should -BeFalse
            (Test-ScoutBuilderUsbTarget -Candidate (New-Usb -Letter '')).Allowed | Should -BeFalse
        }
    }

    Context 'Copy-ScoutIsoToUsb' {
        It 'refuses a disallowed target before touching the ISO' {
            { Copy-ScoutIsoToUsb -IsoPath $script:wim -Candidate (New-Usb -FileSystem 'exFAT') -Confirm:$false } |
                Should -Throw '*USB target refused*FAT32*'
        }

        It 'does nothing under -WhatIf' {
            $iso = Join-Path $TestDrive 'a.iso'
            Set-Content -LiteralPath $iso -Value 'x'
            Copy-ScoutIsoToUsb -IsoPath $iso -Candidate (New-Usb) -WhatIf | Should -BeNullOrEmpty
        }
    }
    Context 'Get-ScoutAdkPrerequisiteStatus' {
        It 'reports both downloads missing for an empty root' {
            $s = Get-ScoutAdkPrerequisiteStatus -AdkRoot (Join-Path $TestDrive 'noadk')
            $s.Ready | Should -BeFalse
            $s.Missing.Count | Should -Be 2
        }

        It 'reports only the add-on missing when just the ADK is installed' {
            $adk = Join-Path $TestDrive 'adk1'
            New-Item -ItemType Directory -Path (Join-Path $adk 'Deployment Tools') -Force | Out-Null
            $s = Get-ScoutAdkPrerequisiteStatus -AdkRoot $adk
            $s.DeploymentToolsFound | Should -BeTrue
            $s.WinPeAddonFound | Should -BeFalse
            $s.Missing | Should -Be @('Windows PE add-on for the ADK (a separate download)')
        }

        It 'is ready when both are present' {
            $adk = Join-Path $TestDrive 'adk2'
            New-Item -ItemType Directory -Path (Join-Path $adk 'Deployment Tools') -Force | Out-Null
            $wimDir = Join-Path $adk 'Windows Preinstallation Environment\amd64\en-us'
            New-Item -ItemType Directory -Path $wimDir -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $wimDir 'winpe.wim') -Value 'x'
            (Get-ScoutAdkPrerequisiteStatus -AdkRoot $adk).Ready | Should -BeTrue
        }
    }

    Context 'Get-ScoutBuilderDataRoot' {
        It 'uses the checkout itself for a source tree' {
            $r = Get-ScoutBuilderDataRoot -PlatformRoot 'C:\Dev\somewhere'
            $r.IsInstalled | Should -BeFalse
            $r.WorkRoot | Should -BeNullOrEmpty
        }

        It 'uses ProgramData\EVAC for a copy installed under Program Files' {
            $pf = [Environment]::GetEnvironmentVariable('ProgramFiles')
            if (-not $pf) { Set-ItResult -Skipped -Because 'no ProgramFiles on this host'; return }
            $r = Get-ScoutBuilderDataRoot -PlatformRoot (Join-Path $pf 'EVAC')
            $r.IsInstalled | Should -BeTrue
            $r.WorkRoot | Should -BeLike '*\EVAC\work\EVAC-Scout'
            $r.WlanDestination | Should -BeLike '*\EVAC\wlan-package\bundle'
        }

        It 'passes a work root to the build only when one is given' {
            $a = ConvertTo-ScoutBuildArgumentList -BuildScriptPath 'C:\b\i.ps1' -SourceWim 'C:\w\winpe.wim' `
                -OutputFolder 'C:\o' -BaseName 'n' -WorkRoot 'C:\ProgramData\EVAC\work\EVAC-Scout'
            $a[($a.IndexOf('-WorkRoot') + 1)] | Should -Be 'C:\ProgramData\EVAC\work\EVAC-Scout'
            (ConvertTo-ScoutBuildArgumentList -BuildScriptPath 'C:\b\i.ps1' -SourceWim 'C:\w\winpe.wim' `
                -OutputFolder 'C:\o' -BaseName 'n') | Should -Not -Contain '-WorkRoot'
        }

        It 'finds a wireless bundle prepared in the installed data folder' {
            $data = Join-Path $TestDrive 'pdata'
            $dir = Join-Path $data 'wlan-package\bundle'
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $dir 'wlan-package.json') -Value '{}'
            (Get-ScoutOptionalBundle -Kind Wireless -RepositoryRoot (Join-Path $TestDrive 'norepo') -DataRoot $data).Path | Should -Be $dir
        }
    }

    Context 'Get-ScoutOptionalBundle' {
        It 'reports nothing found for an empty repository and gives the default path' {
            $b = Get-ScoutOptionalBundle -Kind Browser -RepositoryRoot (Join-Path $TestDrive 'emptyrepo')
            $b.Found | Should -BeFalse
            $b.DefaultPath | Should -BeLike '*portable-chromium*evac-software-bundle'
        }

        It 'finds a prepared browser bundle only when its manifest exists' {
            $repo = Join-Path $TestDrive 'repo1'
            $dir = Join-Path $repo 'work\portable-chromium\evac-software-bundle'
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            (Get-ScoutOptionalBundle -Kind Browser -RepositoryRoot $repo).Found | Should -BeFalse
            Set-Content -LiteralPath (Join-Path $dir 'chromium-package.json') -Value '{}'
            $b = Get-ScoutOptionalBundle -Kind Browser -RepositoryRoot $repo
            $b.Found | Should -BeTrue
            $b.Path | Should -Be $dir
        }

        It 'finds a browser bundle shipped in an installed bundles folder' {
            $repo = Join-Path $TestDrive 'repo3'
            $dir = Join-Path $repo 'bundles\portable-chromium'
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $dir 'chromium-package.json') -Value '{}'
            (Get-ScoutOptionalBundle -Kind Browser -RepositoryRoot $repo).Path | Should -Be $dir
        }

        It 'finds a prepared wireless bundle by its manifest' {
            $repo = Join-Path $TestDrive 'repo2'
            $dir = Join-Path $repo 'work\wlan-package\bundle'
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $dir 'wlan-package.json') -Value '{}'
            (Get-ScoutOptionalBundle -Kind Wireless -RepositoryRoot $repo).Found | Should -BeTrue
        }
    }

    Context 'Get-ScoutAdkCandidateRoot' {
        It 'always lists the default Program Files location first' {
            $roots = @(Get-ScoutAdkCandidateRoot)
            $roots[0] | Should -BeLike '*Windows Kits*Assessment and Deployment Kit'
        }

        It 'returns no duplicates' {
            $roots = @(Get-ScoutAdkCandidateRoot)
            $roots.Count | Should -Be (@($roots | Select-Object -Unique)).Count
        }

        It 'checks an explicit root on its own and reports where it looked' {
            $s = Get-ScoutAdkPrerequisiteStatus -AdkRoot (Join-Path $TestDrive 'custom-adk')
            $s.CheckedLocations.Count | Should -Be 1
            $s.AdkRoot | Should -Be (Join-Path $TestDrive 'custom-adk')
            $s.BaseWim | Should -BeLike '*winpe.wim'
        }
    }

    Context 'Test-ScoutAdkInstallerFact' {
        BeforeAll {
            function New-Fact {
                param ($Name = 'adkwinpesetup.exe', $Status = 'Valid', $Subject = 'CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US', $Version = '10.1.26100.2454')
                [pscustomobject]@{ FileName = $Name; SignatureStatus = $Status; SignerSubject = $Subject; FileVersion = $Version }
            }
        }

        It 'allows a Microsoft-signed add-on matching the installed ADK' {
            $r = Test-ScoutAdkInstallerFact -Fact (New-Fact) -InstalledAdkVersion '10.1.26100.2454'
            $r.Allowed | Should -BeTrue
            $r.Kind | Should -Be 'WinPEAddon'
        }

        It 'accepts a browser-renamed copy such as adkwinpesetup (1).exe' {
            (Test-ScoutAdkInstallerFact -Fact (New-Fact -Name 'adkwinpesetup (1).exe') -InstalledAdkVersion '10.1.26100.2454').Allowed | Should -BeTrue
        }

        It 'refuses unknown file names, bad signatures and other signers' {
            (Test-ScoutAdkInstallerFact -Fact (New-Fact -Name 'setup.exe') -InstalledAdkVersion '10.1.26100.2454').Allowed | Should -BeFalse
            (Test-ScoutAdkInstallerFact -Fact (New-Fact -Status 'NotSigned' -Subject '') -InstalledAdkVersion '10.1.26100.2454').Allowed | Should -BeFalse
            (Test-ScoutAdkInstallerFact -Fact (New-Fact -Subject 'CN=Contoso Ltd') -InstalledAdkVersion '10.1.26100.2454').Allowed | Should -BeFalse
            (Test-ScoutAdkInstallerFact -Fact (New-Fact -Subject 'CN=Not Microsoft Corporation Fake') -InstalledAdkVersion '10.1.26100.2454').Allowed | Should -BeFalse
        }

        It 'refuses an add-on for a different ADK version or when no ADK is installed' {
            (Test-ScoutAdkInstallerFact -Fact (New-Fact -Version '10.1.22621.1') -InstalledAdkVersion '10.1.26100.2454').Allowed | Should -BeFalse
            (Test-ScoutAdkInstallerFact -Fact (New-Fact) -InstalledAdkVersion '').Allowed | Should -BeFalse
        }

        It 'does not require a version match for the ADK installer itself' {
            $r = Test-ScoutAdkInstallerFact -Fact (New-Fact -Name 'adksetup.exe' -Version '10.1.1.1') -InstalledAdkVersion ''
            $r.Allowed | Should -BeTrue
            $r.Kind | Should -Be 'Adk'
        }
    }

    Context 'Start-ScoutAdkInstaller' {
        It 'refuses an unsigned file without launching anything' -Skip:([Environment]::OSVersion.Platform -ne 'Win32NT') {
            $fake = Join-Path $TestDrive 'adkwinpesetup.exe'
            Set-Content -LiteralPath $fake -Value 'not an installer'
            { Start-ScoutAdkInstaller -Path $fake -InstalledAdkVersion '10.1.26100.2454' } | Should -Throw '*Installer refused*'
        }
    }
}
