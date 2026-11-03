#Requires -Version 5.1
Describe 'Experimental WLAN support package' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Wlan/Recovery.Wlan.psd1') -Force
        function Update-TestWlanManifest {
            param([scriptblock]$Mutate)
            $targets = @{
                'wlansvc.dll' = 'System32'; 'wlanapi.dll' = 'System32'; 'wlanmsm.dll' = 'System32'; 'nwifi.sys' = 'System32/drivers'
            }
            $records = foreach ($name in $targets.Keys) {
                $path = Join-Path $script:bundle ('files/{0}/{1}' -f $targets[$name], $name)
                [pscustomobject]@{
                    Path = ('files/{0}/{1}' -f $targets[$name], $name); Target = ('{0}/{1}' -f $targets[$name], $name)
                    SizeBytes = [UInt64](Get-Item -LiteralPath $path).Length
                    Sha256 = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
                }
            }
            $script:manifest = [pscustomobject]@{
                SchemaId = 'winpe-recovery.wlan-package'; SchemaVersion = '1.0'; Architecture = 'amd64'; SourceBuild = '10.0.26100.9549'
                Files = @($records)
                Services = @(
                    [pscustomobject]@{ Name = 'NativeWifiP'; Kind = 'Driver'; Keys = @([pscustomobject]@{ SubKey = ''; Values = @([pscustomobject]@{ Name = 'Type'; Kind = 'DWord'; Data = 1 }) }) }
                    [pscustomobject]@{ Name = 'WlanSvc'; Kind = 'Service'; Keys = @([pscustomobject]@{ SubKey = ''; Values = @([pscustomobject]@{ Name = 'Start'; Kind = 'DWord'; Data = 3 }) }) }
                )
                SvchostGroups = @([pscustomobject]@{ Group = 'LocalSystemNetworkRestricted'; Service = 'WlanSvc' })
                StartOrder = @('NativeWifiP', 'WlanSvc')
            }
            if ($Mutate) { & $Mutate }
            $script:manifest | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $script:bundle 'wlan-package.json') -Encoding UTF8
        }
    }
    BeforeEach {
        $script:platform = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:bundle = Join-Path $script:platform 'tools/wlan'
        foreach ($dir in 'System32', 'System32/drivers') { [void](New-Item -ItemType Directory -Path (Join-Path $script:bundle "files/$dir") -Force) }
        foreach ($name in 'wlansvc.dll', 'wlanapi.dll', 'wlanmsm.dll') { Set-Content -LiteralPath (Join-Path $script:bundle "files/System32/$name") -Value "test $name" }
        Set-Content -LiteralPath (Join-Path $script:bundle 'files/System32/drivers/nwifi.sys') -Value 'test nwifi'
        Update-TestWlanManifest
        $script:context = [pscustomobject]@{ PlatformRoot = $script:platform; Environment = [pscustomobject]@{ IsWinPE = $true } }
    }

    It 'verifies a complete, hashed package' {
        $package = Get-RecoveryWlanPackage -Root $script:bundle
        $package.SourceBuild | Should -Be '10.0.26100.9549'
        @($package.Files).Count | Should -Be 4
    }
    It 'rejects a tampered file' {
        Add-Content -LiteralPath (Join-Path $script:bundle 'files/System32/wlansvc.dll') -Value 'tamper'
        { Get-RecoveryWlanPackage -Root $script:bundle } | Should -Throw '*failed verification*'
    }
    It 'rejects unlisted files, unsafe targets and services outside the allowlist' {
        Set-Content -LiteralPath (Join-Path $script:bundle 'files/System32/extra.dll') -Value 'x'
        { Get-RecoveryWlanPackage -Root $script:bundle } | Should -Throw '*unlisted*'
        Remove-Item -LiteralPath (Join-Path $script:bundle 'files/System32/extra.dll')
        Update-TestWlanManifest { $script:manifest.Files[0].Target = '../Windows/evil.dll' }
        { Get-RecoveryWlanPackage -Root $script:bundle } | Should -Throw '*unsafe*'
        Update-TestWlanManifest { $script:manifest.Services[0].Name = 'RpcSs' }
        { Get-RecoveryWlanPackage -Root $script:bundle } | Should -Throw '*allowlist*'
    }
    It 'accepts the WifiCx dependency driver services' {
        Update-TestWlanManifest { $script:manifest.Services = @($script:manifest.Services) + @([pscustomobject]@{ Name = 'WifiCx'; Kind = 'Driver'; Keys = @() }, [pscustomobject]@{ Name = 'NetAdapterCx'; Kind = 'Driver'; Keys = @() }) }
        { Get-RecoveryWlanPackage -Root $script:bundle } | Should -Not -Throw
    }
    It 'requires the core Wi-Fi components' {
        Update-TestWlanManifest { $script:manifest.Files = @($script:manifest.Files | Where-Object Target -ne 'System32/drivers/nwifi.sys') }
        Remove-Item -LiteralPath (Join-Path $script:bundle 'files/System32/drivers/nwifi.sys')
        { Get-RecoveryWlanPackage -Root $script:bundle } | Should -Throw '*missing required*'
    }
    It 'reports an absent package without changing anything' {
        Remove-Item -LiteralPath $script:bundle -Recurse -Force
        Mock -ModuleName Recovery.Wlan Copy-RecoveryWlanFile {}
        (Install-RecoveryWlanStack -PlatformContext $script:context).State | Should -Be 'NotIncluded'
        Should -Invoke -ModuleName Recovery.Wlan Copy-RecoveryWlanFile -Times 0
    }
    It 'does nothing outside WinPE' {
        Mock -ModuleName Recovery.Wlan Copy-RecoveryWlanFile {}
        $dev = [pscustomobject]@{ PlatformRoot = $script:platform; Environment = [pscustomobject]@{ IsWinPE = $false } }
        (Install-RecoveryWlanStack -PlatformContext $dev).State | Should -Be 'NotWinPE'
        Should -Invoke -ModuleName Recovery.Wlan Copy-RecoveryWlanFile -Times 0
    }
    It 'copies, registers and starts the stack once' {
        $runtime = Join-Path $script:platform 'X'
        Mock -ModuleName Recovery.Wlan Get-RecoveryWlanSystemRoot { $runtime }.GetNewClosure()
        Mock -ModuleName Recovery.Wlan Test-RecoveryWlanServiceRegistered { $false }
        Mock -ModuleName Recovery.Wlan Copy-RecoveryWlanFile { $true }
        Mock -ModuleName Recovery.Wlan Set-RecoveryWlanServiceKey { $true }
        Mock -ModuleName Recovery.Wlan Set-RecoveryWlanSvchostGroup { $true }
        Mock -ModuleName Recovery.Wlan Set-RecoveryWlanNetshHelper { $true }
        Mock -ModuleName Recovery.Wlan Start-RecoveryWlanService {}
        $result = Install-RecoveryWlanStack -PlatformContext $script:context
        $result.State | Should -Be 'Installed'
        @($result.Copied).Count | Should -Be 4
        $result.ServicesStarted | Should -Be @('NativeWifiP', 'WlanSvc')
        Should -Invoke -ModuleName Recovery.Wlan Set-RecoveryWlanServiceKey -Times 2
        Should -Invoke -ModuleName Recovery.Wlan Set-RecoveryWlanSvchostGroup -Times 1 -ParameterFilter { $Group -eq 'LocalSystemNetworkRestricted' -and $Service -eq 'WlanSvc' }
    }
    It 'is idempotent once WlanSvc and its DLL exist' {
        $runtime = Join-Path $script:platform 'X'
        [void](New-Item -ItemType Directory -Path (Join-Path $runtime 'System32') -Force)
        Set-Content -LiteralPath (Join-Path $runtime 'System32/wlansvc.dll') -Value 'present'
        Mock -ModuleName Recovery.Wlan Get-RecoveryWlanSystemRoot { $runtime }.GetNewClosure()
        Mock -ModuleName Recovery.Wlan Test-RecoveryWlanServiceRegistered { $true }
        Mock -ModuleName Recovery.Wlan Copy-RecoveryWlanFile { $true }
        (Install-RecoveryWlanStack -PlatformContext $script:context).State | Should -Be 'AlreadyInstalled'
        Should -Invoke -ModuleName Recovery.Wlan Copy-RecoveryWlanFile -Times 0
    }
    It 'reports a service that fails to start without hiding the install' {
        Mock -ModuleName Recovery.Wlan Get-RecoveryWlanSystemRoot { Join-Path $TestDrive 'X' }
        Mock -ModuleName Recovery.Wlan Test-RecoveryWlanServiceRegistered { $false }
        Mock -ModuleName Recovery.Wlan Copy-RecoveryWlanFile { $true }
        Mock -ModuleName Recovery.Wlan Set-RecoveryWlanServiceKey { $true }
        Mock -ModuleName Recovery.Wlan Set-RecoveryWlanSvchostGroup { $true }
        Mock -ModuleName Recovery.Wlan Set-RecoveryWlanNetshHelper { $true }
        Mock -ModuleName Recovery.Wlan Start-RecoveryWlanService { throw 'boom' } -ParameterFilter { $Name -eq 'WlanSvc' }
        Mock -ModuleName Recovery.Wlan Start-RecoveryWlanService {} -ParameterFilter { $Name -ne 'WlanSvc' }
        $result = Install-RecoveryWlanStack -PlatformContext $script:context
        $result.State | Should -Be 'InstalledNotStarted'
        $result.Warnings[0] | Should -BeLike '*WlanSvc*boom*'
    }
    It 'includes only an explicitly selected package in build planning' {
        Import-Module (Join-Path $root 'build/Recovery.BuildPlanning.psd1') -Force
        [void](New-Item -ItemType Directory -Path (Join-Path $script:platform 'launcher') -Force)
        [void](New-Item -ItemType Directory -Path (Join-Path $script:platform 'src') -Force)
        $source = Join-Path $TestDrive 'source.wim'
        Set-Content -LiteralPath $source -Value 'test source'
        $plain = New-RecoveryImageBuildPlan -SourceWim $source -ImageIndex 1 -PlatformRoot $script:platform
        $plain.WlanRoot | Should -BeNullOrEmpty
        @($plain.PayloadFiles | Where-Object RelativePath -like 'tools/wlan/*').Count | Should -Be 0
        $plan = New-RecoveryImageBuildPlan -SourceWim $source -ImageIndex 1 -PlatformRoot $script:platform -WlanRoot $script:bundle
        @($plan.PayloadFiles | Where-Object RelativePath -like 'tools/wlan/*').Count | Should -Be 5
        $plan.PlannedMutations.Action | Should -Contain 'CopyWlanPackage'
    }
}
