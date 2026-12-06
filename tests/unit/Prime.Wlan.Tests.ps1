#Requires -Version 5.1
Describe 'Experimental WLAN support package' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Wlan/Prime.Wlan.psd1') -Force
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
                SchemaId = 'evac.wlan-package'; SchemaVersion = '1.0'; Architecture = 'amd64'; SourceBuild = '10.0.26100.9549'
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
        $package = Get-PrimeWlanPackage -Root $script:bundle
        $package.SourceBuild | Should -Be '10.0.26100.9549'
        @($package.Files).Count | Should -Be 4
    }
    It 'rejects a tampered file' {
        Add-Content -LiteralPath (Join-Path $script:bundle 'files/System32/wlansvc.dll') -Value 'tamper'
        { Get-PrimeWlanPackage -Root $script:bundle } | Should -Throw '*failed verification*'
    }
    It 'rejects unlisted files, unsafe targets and services outside the allowlist' {
        Set-Content -LiteralPath (Join-Path $script:bundle 'files/System32/extra.dll') -Value 'x'
        { Get-PrimeWlanPackage -Root $script:bundle } | Should -Throw '*unlisted*'
        Remove-Item -LiteralPath (Join-Path $script:bundle 'files/System32/extra.dll')
        Update-TestWlanManifest { $script:manifest.Files[0].Target = '../Windows/evil.dll' }
        { Get-PrimeWlanPackage -Root $script:bundle } | Should -Throw '*unsafe*'
        Update-TestWlanManifest { $script:manifest.Services[0].Name = 'RpcSs' }
        { Get-PrimeWlanPackage -Root $script:bundle } | Should -Throw '*allowlist*'
    }
    It 'accepts the WifiCx dependency driver services' {
        Update-TestWlanManifest { $script:manifest.Services = @($script:manifest.Services) + @([pscustomobject]@{ Name = 'WifiCx'; Kind = 'Driver'; Keys = @() }, [pscustomobject]@{ Name = 'NetAdapterCx'; Kind = 'Driver'; Keys = @() }) }
        { Get-PrimeWlanPackage -Root $script:bundle } | Should -Not -Throw
    }
    It 'requires the core Wi-Fi components' {
        Update-TestWlanManifest { $script:manifest.Files = @($script:manifest.Files | Where-Object Target -ne 'System32/drivers/nwifi.sys') }
        Remove-Item -LiteralPath (Join-Path $script:bundle 'files/System32/drivers/nwifi.sys')
        { Get-PrimeWlanPackage -Root $script:bundle } | Should -Throw '*missing required*'
    }
    It 'reports an absent package without changing anything' {
        Remove-Item -LiteralPath $script:bundle -Recurse -Force
        Mock -ModuleName Prime.Wlan Copy-PrimeWlanFile {}
        (Install-PrimeWlanStack -PlatformContext $script:context).State | Should -Be 'NotIncluded'
        Should -Invoke -ModuleName Prime.Wlan Copy-PrimeWlanFile -Times 0
    }
    It 'does nothing outside WinPE' {
        Mock -ModuleName Prime.Wlan Copy-PrimeWlanFile {}
        $dev = [pscustomobject]@{ PlatformRoot = $script:platform; Environment = [pscustomobject]@{ IsWinPE = $false } }
        (Install-PrimeWlanStack -PlatformContext $dev).State | Should -Be 'NotWinPE'
        Should -Invoke -ModuleName Prime.Wlan Copy-PrimeWlanFile -Times 0
    }
    It 'stages the stack into the offline default control set, then unloads both hives' -Skip:($env:OS -ne 'Windows_NT') {
        $mount = Join-Path $script:platform 'mount'
        $config = Join-Path $mount 'Windows/System32/config'
        [void](New-Item -ItemType Directory -Path $config -Force)
        foreach ($hive in 'SYSTEM','SOFTWARE') { Set-Content -LiteralPath (Join-Path $config $hive) 'test fixture' }
        Mock -ModuleName Prime.Wlan Invoke-PrimeWlanHiveCommand {}
        Mock -ModuleName Prime.Wlan Get-PrimeWlanOfflineServicesKey { "$SystemHiveName\ControlSet002\Services" }
        Mock -ModuleName Prime.Wlan Set-PrimeWlanServiceKey { $true }
        Mock -ModuleName Prime.Wlan Test-PrimeWlanServiceRegistered { $true }
        Mock -ModuleName Prime.Wlan Set-PrimeWlanSvchostGroup { $true }
        Add-PrimeWlanToOfflineImage -MountPath $mount -PackageRoot $script:bundle
        Test-Path -LiteralPath (Join-Path $mount 'Windows/System32/wlansvc.dll') | Should -BeTrue
        Should -Invoke -ModuleName Prime.Wlan Set-PrimeWlanServiceKey -Times 2 -Exactly -ParameterFilter {
            $ServicesKey -like 'EVAC_WLAN_*_SYSTEM\ControlSet002\Services' -and $PackageNames -contains 'NativeWifiP'
        }
        Should -Invoke -ModuleName Prime.Wlan Set-PrimeWlanSvchostGroup -Times 1 -Exactly -ParameterFilter {
            $SoftwareKey -like 'EVAC_WLAN_*_SOFTWARE' -and $Service -eq 'WlanSvc'
        }
        Should -Invoke -ModuleName Prime.Wlan Invoke-PrimeWlanHiveCommand -Times 2 -Exactly -ParameterFilter { $Action -eq 'UNLOAD' }
    }

    It 'unloads SYSTEM if the offline SOFTWARE hive fails to load' -Skip:($env:OS -ne 'Windows_NT') {
        $mount = Join-Path $script:platform 'mount'
        $config = Join-Path $mount 'Windows/System32/config'
        [void](New-Item -ItemType Directory -Path $config -Force)
        foreach ($hive in 'SYSTEM','SOFTWARE') { Set-Content -LiteralPath (Join-Path $config $hive) 'test fixture' }
        Mock -ModuleName Prime.Wlan Invoke-PrimeWlanHiveCommand {}
        Mock -ModuleName Prime.Wlan Invoke-PrimeWlanHiveCommand { throw 'SOFTWARE load failed' } -ParameterFilter {
            $Action -eq 'LOAD' -and $Name -like '*_SOFTWARE'
        }
        { Add-PrimeWlanToOfflineImage -MountPath $mount -PackageRoot $script:bundle } | Should -Throw '*SOFTWARE load failed*'
        Should -Invoke -ModuleName Prime.Wlan Invoke-PrimeWlanHiveCommand -Times 1 -Exactly -ParameterFilter {
            $Action -eq 'UNLOAD' -and $Name -like '*_SYSTEM'
        }
    }

    It 'rejects targeting the live Windows installation' -Skip:($env:OS -ne 'Windows_NT') {
        Mock -ModuleName Prime.Wlan Invoke-PrimeWlanHiveCommand { throw 'not expected' }
        { Add-PrimeWlanToOfflineImage -MountPath (Split-Path -Parent $env:SystemRoot) -PackageRoot $script:bundle } |
            Should -Throw '*offline WinPE image*'
        Should -Invoke -ModuleName Prime.Wlan Invoke-PrimeWlanHiveCommand -Times 0 -Exactly
    }

    It 'does not report a manifest or registry key alone as an installed service' -Skip:($env:OS -ne 'Windows_NT') {
        Mock -ModuleName Prime.Wlan Get-Service {} -ParameterFilter { $Name -eq 'WlanSvc' }
        Mock -ModuleName Prime.Wlan Test-PrimeWlanServiceRegistered { $true }
        Mock -ModuleName Prime.Wlan Set-PrimeWlanServiceKey { throw 'not expected' }
        $result = Install-PrimeWlanStack -PlatformContext $script:context
        $result.State | Should -Be 'NotRegistered'
        $result.Warnings[0] | Should -BeLike '*Rebuild Scout*'
        Should -Invoke -ModuleName Prime.Wlan Set-PrimeWlanServiceKey -Times 0 -Exactly
    }

    It 'does not restart a running WlanSvc' -Skip:($env:OS -ne 'Windows_NT') {
        Mock -ModuleName Prime.Wlan Get-Service { [pscustomobject]@{Status='Running'} } -ParameterFilter { $Name -eq 'WlanSvc' }
        Mock -ModuleName Prime.Wlan Start-PrimeWlanService { throw 'not expected' }
        (Install-PrimeWlanStack -PlatformContext $script:context).State | Should -Be 'AlreadyInstalled'
        Should -Invoke -ModuleName Prime.Wlan Start-PrimeWlanService -Times 0 -Exactly
    }

    It 'starts the registered but stopped service on demand' -Skip:($env:OS -ne 'Windows_NT') {
        Mock -ModuleName Prime.Wlan Get-Service { [pscustomobject]@{Status='Stopped'} } -ParameterFilter { $Name -eq 'WlanSvc' }
        Mock -ModuleName Prime.Wlan Start-PrimeWlanService {}
        $result = Install-PrimeWlanStack -PlatformContext $script:context
        $result.State | Should -Be 'Installed'
        $result.ServicesStarted | Should -Be @('NativeWifiP','WlanSvc')
    }

    It 'reports a service that fails to start without hiding the cause' -Skip:($env:OS -ne 'Windows_NT') {
        Mock -ModuleName Prime.Wlan Get-Service { [pscustomobject]@{Status='Stopped'} } -ParameterFilter { $Name -eq 'WlanSvc' }
        Mock -ModuleName Prime.Wlan Start-PrimeWlanService { throw 'boom' } -ParameterFilter { $Name -eq 'WlanSvc' }
        Mock -ModuleName Prime.Wlan Start-PrimeWlanService {} -ParameterFilter { $Name -ne 'WlanSvc' }
        $result = Install-PrimeWlanStack -PlatformContext $script:context
        $result.State | Should -Be 'InstalledNotStarted'
        $result.Warnings[0] | Should -BeLike '*WlanSvc*boom*'
    }

    It 'includes only an explicitly selected package in build planning' {
        Import-Module (Join-Path $root 'build/Scout.BuildPlanning.psd1') -Force
        [void](New-Item -ItemType Directory -Path (Join-Path $script:platform 'launcher') -Force)
        [void](New-Item -ItemType Directory -Path (Join-Path $script:platform 'src') -Force)
        $source = Join-Path $TestDrive 'source.wim'
        Set-Content -LiteralPath $source -Value 'test source'
        $plain = New-ScoutImageBuildPlan -SourceWim $source -ImageIndex 1 -PlatformRoot $script:platform
        $plain.WlanRoot | Should -BeNullOrEmpty
        @($plain.PayloadFiles | Where-Object RelativePath -like 'tools/wlan/*').Count | Should -Be 0
        $plan = New-ScoutImageBuildPlan -SourceWim $source -ImageIndex 1 -PlatformRoot $script:platform -WlanRoot $script:bundle
        @($plan.PayloadFiles | Where-Object RelativePath -like 'tools/wlan/*').Count | Should -Be 5
        $plan.PlannedMutations.Action | Should -Contain 'CopyWlanPackage'
        $plan.PlannedMutations.Action | Should -Contain 'StageOfflineWlanStack'
        $plain.PlannedMutations.Action | Should -Not -Contain 'StageOfflineWlanStack'
    }
}
