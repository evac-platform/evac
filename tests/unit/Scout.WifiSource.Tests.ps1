#Requires -Version 5.1
Describe 'Optional native Wi-Fi source' {
    BeforeAll {
        $root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
        Import-Module (Join-Path $root 'build/Scout.WifiSource.psm1') -Force
        Import-Module (Join-Path $root 'build/Scout.BuilderModel.psm1') -Force
    }
    BeforeEach {
        Mock Start-Process -ModuleName Scout.WifiSource { throw 'Unexpected process' }
        Mock Invoke-ScoutElevationBrokerOperation -ModuleName Scout.WifiSource { throw 'Unexpected broker request' }
        Mock Get-ScoutWifiSourceLayout -ModuleName Scout.WifiSource {
            [pscustomobject]@{Helper = (Join-Path $TestDrive 'helper.exe'); Source = (Join-Path $TestDrive 'source.wim')}
        }
    }
    It 'does no discovery or elevation when off' {
        Invoke-ScoutWifiSourcePreparation | Should -BeNullOrEmpty
        Should -Invoke Get-ScoutWifiSourceLayout -ModuleName Scout.WifiSource -Times 0
        Should -Invoke Start-Process -ModuleName Scout.WifiSource -Times 0
    }
    It 'reviews without source preparation or UAC' {
        Invoke-ScoutWifiSourcePreparation -Enabled -Review | Should -Match 'disposable copy'
        Should -Invoke Get-ScoutWifiSourceLayout -ModuleName Scout.WifiSource -Times 0
        Should -Invoke Start-Process -ModuleName Scout.WifiSource -Times 0
    }
    It 'mentions the administrator provision option in the read-only review' {
        Invoke-ScoutWifiSourcePreparation -Enabled -Review | Should -Match 'fixed administrator-provisioned WinRE'
        Should -Invoke Get-ScoutWifiSourceLayout -ModuleName Scout.WifiSource -Times 0
    }
    It 'reports the MSI prerequisite without elevating checkout scripts' {
        { Invoke-ScoutWifiSourcePreparation -Enabled } | Should -Throw '*MSI-installed*'
        Should -Invoke Start-Process -ModuleName Scout.WifiSource -Times 0
    }
    It 'queues only the fixed source action and never requests per-build elevation' {
        Set-Content (Join-Path $TestDrive 'helper.exe') 'fixture'
        Set-Content (Join-Path $TestDrive 'source.wim') 'fixture'
        Mock Assert-ScoutWifiHelperPath -ModuleName Scout.WifiSource {}
        Mock Invoke-ScoutElevationBrokerOperation -ModuleName Scout.WifiSource { [pscustomobject]@{Success=$true} }
        Invoke-ScoutWifiSourcePreparation -Enabled | Should -Be (Join-Path $TestDrive 'source.wim')
        Should -Invoke Invoke-ScoutElevationBrokerOperation -ModuleName Scout.WifiSource -Times 1 -Exactly -ParameterFilter {
            $Operation -eq 'Prepare-WinreWifiSource' -and -not $ImagePath -and -not $MountPath -and -not $PackagePath
        }
        Should -Invoke Start-Process -ModuleName Scout.WifiSource -Times 0
    }
    It 'does not reuse stale output after broker failure' {
        Set-Content (Join-Path $TestDrive 'helper.exe') 'fixture'
        Set-Content (Join-Path $TestDrive 'source.wim') 'stale'
        Mock Assert-ScoutWifiHelperPath -ModuleName Scout.WifiSource {}
        Mock Invoke-ScoutElevationBrokerOperation -ModuleName Scout.WifiSource { throw 'Wi-Fi helper could not validate the registered recovery image.' }
        { Invoke-ScoutWifiSourcePreparation -Enabled } | Should -Throw '*could not validate*'
    }
    It 'requires the fixed protected output after a successful reply' {
        Set-Content (Join-Path $TestDrive 'helper.exe') 'fixture'
        Mock Assert-ScoutWifiHelperPath -ModuleName Scout.WifiSource {}
        Mock Invoke-ScoutElevationBrokerOperation -ModuleName Scout.WifiSource { [pscustomobject]@{Success=$true} }
        Mock Test-Path -ModuleName Scout.WifiSource { $true }
        Mock Test-Path -ModuleName Scout.WifiSource { $false } -ParameterFilter { $LiteralPath -eq (Join-Path $TestDrive 'source.wim') }
        { Invoke-ScoutWifiSourcePreparation -Enabled } | Should -Throw '*did not produce*'
    }
    It 'refuses untrusted helper paths before requesting UAC' {
        Set-Content (Join-Path $TestDrive 'helper.exe') 'fixture'
        Mock Assert-ScoutWifiHelperPath -ModuleName Scout.WifiSource { throw 'User-writable helper' }
        { Invoke-ScoutWifiSourcePreparation -Enabled } | Should -Throw '*User-writable*'
        Should -Invoke Start-Process -ModuleName Scout.WifiSource -Times 0
    }
    It 'keeps the option absent by default and carries explicit selection' {
        $args = @{BuildScriptPath='build.ps1';SourceWim='base.wim';OutputFolder=$TestDrive;BaseName='test'}
        $off = ConvertTo-ScoutBuildArgumentList @args
        $on = ConvertTo-ScoutBuildArgumentList @args -IncludeWifi
        $off | Should -Not -Contain '-IncludeWifi'
        $on | Should -Contain '-IncludeWifi'
    }
    It 'rejects a missing native stack' {
        { Assert-ScoutNativeWifi -MountPath $TestDrive } | Should -Throw '*lacks native WLAN*'
    }
    It 'accepts only valid Microsoft signatures for all native files' -Skip:($env:OS -ne 'Windows_NT') {
        Mock Test-Path -ModuleName Scout.WifiSource { $true }
        Mock Get-AuthenticodeSignature -ModuleName Scout.WifiSource {
            [pscustomobject]@{Status='Valid';SignerCertificate=[pscustomobject]@{Subject='CN=Windows, O=Microsoft Corporation, C=US'}}
        }
        { Assert-ScoutNativeWifi -MountPath $TestDrive } | Should -Not -Throw
        Should -Invoke Get-AuthenticodeSignature -ModuleName Scout.WifiSource -Times 4
    }
    It 'rejects unsigned or invalid native files' -Skip:($env:OS -ne 'Windows_NT') {
        Mock Test-Path -ModuleName Scout.WifiSource { $true }
        Mock Get-AuthenticodeSignature -ModuleName Scout.WifiSource { [pscustomobject]@{Status='NotSigned';SignerCertificate=$null} }
        { Assert-ScoutNativeWifi -MountPath $TestDrive } | Should -Throw '*signature verification failed*'
    }
    It 'verifies an offline catalog for the exact expected WLAN members' -Skip:($env:OS -ne 'Windows_NT') {
        Mock Test-Path -ModuleName Scout.WifiSource { $true }
        Mock Get-AuthenticodeSignature -ModuleName Scout.WifiSource {
            if ($LiteralPath -match 'wlanapi\.dll$') {
                return [pscustomobject]@{Status='Valid';SignerCertificate=[pscustomobject]@{Subject='CN=Windows, O=Microsoft Corporation, C=US'}}
            }
            return [pscustomobject]@{Status='NotSigned';SignerCertificate=$null}
        }
        Mock Invoke-ScoutWlanCatalogVerification -ModuleName Scout.WifiSource { $true }
        { Assert-ScoutNativeWifi -MountPath $TestDrive } | Should -Not -Throw
        Should -Invoke Invoke-ScoutWlanCatalogVerification -ModuleName Scout.WifiSource -Exactly -Times 3 -ParameterFilter {
            $Catalog -match 'WinPE-OneCoreUAP-WiFi-Package.*26100\.1\.cat$' -and $Member -notmatch 'wlanapi'
        }
    }
    It 'fails closed on an invalid embedded signature without consulting a catalog' -Skip:($env:OS -ne 'Windows_NT') {
        Mock Test-Path -ModuleName Scout.WifiSource { $true }
        Mock Get-AuthenticodeSignature -ModuleName Scout.WifiSource {
            [pscustomobject]@{Status='HashMismatch';SignerCertificate=$null}
        }
        Mock Invoke-ScoutWlanCatalogVerification -ModuleName Scout.WifiSource { $true }
        { Assert-ScoutNativeWifi -MountPath $TestDrive } | Should -Throw '*signature verification failed*'
        Should -Invoke Invoke-ScoutWlanCatalogVerification -ModuleName Scout.WifiSource -Exactly -Times 0
    }
    It 'rejects an unrelated signer even if the signature is valid' -Skip:($env:OS -ne 'Windows_NT') {
        Mock Test-Path -ModuleName Scout.WifiSource { $true }
        Mock Get-AuthenticodeSignature -ModuleName Scout.WifiSource {
            [pscustomobject]@{Status='Valid';SignerCertificate=[pscustomobject]@{Subject='CN=Microsoft Corporation Fake, O=Other'}}
        }
        { Assert-ScoutNativeWifi -MountPath $TestDrive } | Should -Throw '*signature verification failed*'
    }
    It 'refuses a reparse helper before reading ACLs or requesting UAC' -Skip:($env:OS -ne 'Windows_NT') {
        Set-Content (Join-Path $TestDrive 'helper.exe') 'fixture'
        Mock Get-Item -ModuleName Scout.WifiSource { [pscustomobject]@{Attributes=[IO.FileAttributes]::ReparsePoint} }
        Mock Get-Acl -ModuleName Scout.WifiSource { throw 'Must not inspect linked ACL' }
        { Invoke-ScoutWifiSourcePreparation -Enabled } | Should -Throw '*Redirected*'
        Should -Invoke Get-Acl -ModuleName Scout.WifiSource -Times 0
        Should -Invoke Start-Process -ModuleName Scout.WifiSource -Times 0
    }
    It 'refuses user-writable helper code before UAC' -Skip:($env:OS -ne 'Windows_NT') {
        Set-Content (Join-Path $TestDrive 'helper.exe') 'fixture'
        Mock Get-Acl -ModuleName Scout.WifiSource {
            $acl = New-Object Security.AccessControl.FileSecurity
            $acl.SetOwner((New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')))
            $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule(
                (New-Object Security.Principal.SecurityIdentifier('S-1-5-32-545')), 'Write', 'Allow')))
            $acl
        }
        { Invoke-ScoutWifiSourcePreparation -Enabled } | Should -Throw '*User-writable*'
        Should -Invoke Start-Process -ModuleName Scout.WifiSource -Times 0
    }
    It 'refuses external helper configuration' {
        Set-Content (Join-Path $TestDrive 'helper.exe') 'fixture'
        Set-Content (Join-Path $TestDrive 'helper.exe.config') 'fixture'
        { Invoke-ScoutWifiSourcePreparation -Enabled } | Should -Throw '*configuration*'
        Should -Invoke Start-Process -ModuleName Scout.WifiSource -Times 0
    }
    It 'keeps CLI Wi-Fi review read-only without source inspection' {
        Mock Import-Module {}
        & (Join-Path $root 'build/Invoke-ScoutBuild.ps1') -SourceWim 'unused.wim' -ImageIndex 1 -IncludeWifi
        Should -Invoke Start-Process -ModuleName Scout.WifiSource -Times 0
    }
    It 'plans copied-shell suppression only for explicit native Wi-Fi' {
        Import-Module (Join-Path $root 'build/Scout.BuildPlanning.psd1') -Force
        $platform = Join-Path $TestDrive 'plan-platform'
        [void][IO.Directory]::CreateDirectory((Join-Path $platform 'launcher'))
        [void][IO.Directory]::CreateDirectory((Join-Path $platform 'src/Example'))
        Set-Content (Join-Path $platform 'launcher/Start-Prime.ps1') '# fixture'
        Set-Content (Join-Path $platform 'source.wim') 'fixture'
        $params = @{PlatformRoot=$platform;SourceWim=(Join-Path $platform 'source.wim');ImageIndex=1}
        $off = New-ScoutImageBuildPlan @params
        $on = New-ScoutImageBuildPlan @params -IncludeWifi
        $off.IncludeWifi | Should -BeFalse
        $off.PlannedMutations.Action | Should -Not -Contain 'SuppressCopiedWinreShell'
        $on.IncludeWifi | Should -BeTrue
        $on.PlannedMutations.Action | Should -Contain 'VerifySignedNativeWlan'
        $on.PlannedMutations.Action | Should -Contain 'SuppressCopiedWinreShell'
        Get-Content (Join-Path $platform 'source.wim') | Should -Be 'fixture'
    }
}

Describe 'Fixed source helper security and packaging' -Skip:($env:OS -ne 'Windows_NT') {
    BeforeAll {
        $root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
        $dll = Join-Path $TestDrive 'WinreSourceTests.dll'
        $csc = Join-Path $env:SystemRoot 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
        & $csc /nologo /target:library /platform:x64 ("/out:$dll") (Join-Path $root 'installer/WinreSourceBroker.cs')
        if ($LASTEXITCODE -ne 0) { throw 'Helper compilation failed.' }
        [void][Reflection.Assembly]::Load([IO.File]::ReadAllBytes($dll))
        & $csc /nologo /target:exe /platform:x64 ("/out:$(Join-Path $TestDrive 'SourceHelper.exe')") `
            ("/win32manifest:$(Join-Path $root 'installer/WinreSourceBroker.manifest')") (Join-Path $root 'installer/WinreSourceBroker.cs')
        if ($LASTEXITCODE -ne 0) { throw 'Production helper/manifest compilation failed.' }
    }
    It 'allows Windows servicing hard links only on the exact TrustedInstaller-owned reagentc path' {
        $m = [Evac.Winre.SourceBroker].GetMethod('AllowsFileLinks', [Reflection.BindingFlags]'Static,NonPublic')
        $systemExe = [IO.Path]::Combine([Environment]::SystemDirectory, 'reagentc.exe')
        $trustedInstaller = 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464'
        $m.Invoke($null, [object[]]@($systemExe, [uint32]2, $trustedInstaller)) | Should -BeTrue
        $m.Invoke($null, [object[]]@($systemExe, [uint32]2, 'S-1-5-18')) | Should -BeFalse
        $m.Invoke($null, [object[]]@(([IO.Path]::Combine($TestDrive, 'reagentc.exe')), [uint32]2, $trustedInstaller)) | Should -BeFalse
        $m.Invoke($null, [object[]]@(([IO.Path]::Combine($TestDrive, 'source.wim')), [uint32]2, $trustedInstaller)) | Should -BeFalse
        $m.Invoke($null, [object[]]@($systemExe, [uint32]0, $trustedInstaller)) | Should -BeFalse
    }
    It 'accepts only a single registered local partition location' {
        [Evac.Winre.SourceBroker]::RegisteredLocation('Windows RE location: \\?\GLOBALROOT\device\harddisk2\partition4\Recovery\WindowsRE') |
            Should -Be '\\?\GLOBALROOT\device\harddisk2\partition4\Recovery\WindowsRE'
        foreach ($bad in @('location: \\server\share', 'location: C:\input', '',
                'location: \\?\GLOBALROOT\device\harddisk2\partition4\Recovery\..\other',
                'location: \\?\GLOBALROOT\device\harddisk2\partition4\Recovery\bad.name')) {
            { [Evac.Winre.SourceBroker]::RegisteredLocation($bad) } | Should -Throw
        }
    }
    It 'rejects user-write ACLs and untrusted owners' {
        $acl = New-Object Security.AccessControl.DirectorySecurity
        $admin = New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')
        $users = New-Object Security.Principal.SecurityIdentifier('S-1-5-32-545')
        $acl.SetOwner($admin)
        $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($admin, 'FullControl', 'Allow')))
        { [Evac.Winre.SourceBroker]::CheckAcl($acl, $false) } | Should -Not -Throw
        $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($users, 'Write', 'Allow')))
        { [Evac.Winre.SourceBroker]::CheckAcl($acl, $false) } | Should -Throw
        $acl.SetOwner($users)
        { [Evac.Winre.SourceBroker]::CheckAcl($acl, $true) } | Should -Throw
    }
    It 'keeps the alternate source tied to the protected installation rather than a user path' {
        $m = [Evac.Winre.SourceBroker].GetMethod('ProvisionedInputDirectory', [Reflection.BindingFlags]'Static,NonPublic')
        $m.GetParameters().Count | Should -Be 0
        $m.Invoke($null, $null) | Should -Be (Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'EVAC\WinreInput')
        $code = Get-Content (Join-Path $root 'installer/WinreSourceBroker.cs') -Raw
        $code | Should -Match 'GuardTree\(directory,true,held\)'
        $code | Should -Match 'return Guard\(Path.Combine\(directory,"source.wim"\),false,false,held\)'
        $code | Should -Match 'if\(source==null\) source=OpenRegistered\(held,ref phase\)'
    }
    It 'surfaces registered and owned-source refusal before any staging is reused' {
        $code = Get-Content (Join-Path $root 'broker/Invoke-EvacScoutElevationBroker.ps1') -Raw
        $code | Should -Match '12 \{ throw .*do not change recovery-partition permissions'
        $code | Should -Match '14 \{ throw .*refused the fixed WinreInput'
    }
    It 'rejects a null DACL even with a trusted owner' {
        $acl = New-Object Security.AccessControl.FileSecurity
        $acl.SetSecurityDescriptorSddlForm('O:BAG:BA')
        { [Evac.Winre.SourceBroker]::CheckAcl($acl, $false) } | Should -Throw
    }
    It 'ships only the pinned helper code without any install-time source export' {
        $pack = Get-Content (Join-Path $root 'installer/Build-EvacMsi.ps1') -Raw
        $pack | Should -Match '/win32manifest:'
        $pack | Should -Match 'docs/wlan-support\.md'
        $pack | Should -Match 'Copy-Item -LiteralPath \$winreHelper'
        $pack | Should -Not -Match 'Start-Process.*WinreSource|Verb RunAs'
        [xml]$manifest = Get-Content (Join-Path $root 'installer/WinreSourceBroker.manifest') -Raw
        $manifest.assembly.trustInfo.security.requestedPrivileges.requestedExecutionLevel.level | Should -Be 'requireAdministrator'
        $code = Get-Content (Join-Path $root 'installer/WinreSourceBroker.cs') -Raw
        $code | Should -Match 'args.Length!=0'
        $code | Should -Match '0x02200000' # OPEN_REPARSE_POINT, pin without delete sharing
        $code | Should -Match 'AllowsFileLinks\(path, info\.Links, acl\.GetOwner'
        $code | Should -Not -Match 'SetAccessControl|powershell.exe|schtasks.exe'
    }
}
