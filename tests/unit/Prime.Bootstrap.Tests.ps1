#Requires -Version 5.1

Describe 'Prime.Bootstrap' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path `
            $root `
            'src/Bootstrap/Prime.Bootstrap.psm1'
    }

    BeforeEach {
        foreach ($moduleName in @(
                'Prime.Bootstrap'
                'Prime.Environment'
                'Prime.Logging'
                'Prime.Networking'
                'Prime.Storage'
                'Prime.Time'
            )) {
            Remove-Module $moduleName -ErrorAction SilentlyContinue
        }

        Import-Module $modulePath -Force
    }

    AfterEach {
        foreach ($moduleName in @(
                'Prime.Bootstrap'
                'Prime.Environment'
                'Prime.Logging'
                'Prime.Networking'
                'Prime.Storage'
                'Prime.Time'
            )) {
            Remove-Module $moduleName -ErrorAction SilentlyContinue
        }
    }

    It 'initializes enabled modules and returns their discovery context' {
        $launcherRoot = Join-Path $TestDrive 'launcher'
        $logPath = Join-Path $TestDrive 'bootstrap.log'
        [void] (New-Item -Path $launcherRoot -ItemType Directory -Force)
        $configuration = @"
@{
    SchemaId = 'evac.platform-config'
    SchemaVersion = '1.0'
    Logging = @{
        Enabled = `$true
        Path = '$($logPath.Replace("'", "''"))'
        MinimumLevel = 'Information'
    }
    Modules = @{
        Environment = @{ Enabled = `$true }
        Storage = @{ Enabled = `$true }
        Networking = @{ Enabled = `$true }
        DriverLoading = @{ Enabled = `$true }
        Diagnostics = @{ Enabled = `$true }
    }
}
"@
        Set-Content `
            -LiteralPath (Join-Path $launcherRoot 'config.psd1') `
            -Value $configuration `
            -Encoding UTF8
        Mock -ModuleName Prime.Bootstrap Get-ScoutRuntimeBuildIdentity {
            [pscustomobject]@{
                SchemaId = 'evac.runtime-build'
                PlatformVersion = '0.1.0'
                GitCommit = ('a' * 40)
            }
        }

        $startupStages = New-Object 'System.Collections.Generic.List[int]'
        $progress = {
            param($Completed, $Label)
            $startupStages.Add($Completed)
        }.GetNewClosure()
        $contexts = @(Start-PrimePlatform `
                -PlatformRoot $root `
                -LauncherRoot $launcherRoot -StartupProgress $progress)
        ($startupStages -join ',') | Should -Be '1,2,3,4,5,6,7'
        $contexts.Count | Should -Be 1
        $context = $contexts[0]

        $context.Modules.Environment | Should -Not -BeNullOrEmpty
        $context.Modules.Storage | Should -Not -BeNullOrEmpty
        $context.Modules.Networking | Should -Not -BeNullOrEmpty
        $context.Modules.DriverLoading | Should -Not -BeNullOrEmpty
        $context.Modules.Diagnostics | Should -Not -BeNullOrEmpty
        $context.Time.Initialized | Should -BeTrue
        $context.Time.PSObject.Properties.Name | Should -Contain 'TimeSourceConfidence'
        $context.ModuleStates.Networking.State | Should -Be 'Available'
        $context.ModuleStates.DriverLoading.State | Should -Be 'Available'
        $context.ModuleStates.Diagnostics.State | Should -Be 'Available'
        $context.ContextVersion | Should -Be '1.0'
        $context.SessionId | Should -BeOfType ([Guid])
        $context.Environment | Should -Be $context.Modules.Environment
        $context.Providers.ProviderId | Should -Contain 'microsoft.dism'
        $context.RuntimeIdentity.PlatformVersion | Should -Be '0.1.0'
        $context.Repositories.Count | Should -Be 0
        $context.PlatformDataCandidates.Count | Should -Be 0
        Test-Path -LiteralPath $logPath | Should -BeTrue

        Import-Module (Join-Path $root 'src/Commands/Prime.Commands.psd1') -Force
        $status = Invoke-PrimeCommand -Name platform.status -Context $context
        $status.Status | Should -Be 'Succeeded'
    }

    It 'rejects an invalid embedded runtime build identity' {
        $platformRoot = Join-Path $TestDrive 'invalid-identity'
        [void][IO.Directory]::CreateDirectory($platformRoot)
        [IO.File]::WriteAllText(
            (Join-Path $platformRoot 'build-provenance.json'),
            '{"SchemaId":"wrong"}'
        )

        InModuleScope Prime.Bootstrap -Parameters @{
            TestPlatformRoot = $platformRoot
        } {
            param($TestPlatformRoot)
            {
                Get-ScoutRuntimeBuildIdentity `
                    -PlatformRoot $TestPlatformRoot
            } | Should -Throw '*identity is invalid*'
        }
    }

    It 'does not import or initialize a disabled module' {
        $launcherRoot = Join-Path $TestDrive 'launcher-disabled'
        $logPath = Join-Path $TestDrive 'bootstrap-disabled.log'
        [void] (New-Item -Path $launcherRoot -ItemType Directory -Force)
        $configuration = @"
@{
    SchemaId = 'evac.platform-config'
    SchemaVersion = '1.0'
    Logging = @{
        Enabled = `$true
        Path = '$($logPath.Replace("'", "''"))'
        MinimumLevel = 'Error'
    }
    Modules = @{
        Environment = @{ Enabled = `$true }
        Storage = @{ Enabled = `$true }
        Networking = @{ Enabled = `$false }
        DriverLoading = @{ Enabled = `$false }
        Diagnostics = @{ Enabled = `$false }
    }
}
"@
        Set-Content `
            -LiteralPath (Join-Path $launcherRoot 'config.psd1') `
            -Value $configuration `
            -Encoding UTF8

        $context = Start-PrimePlatform `
            -PlatformRoot $root `
            -LauncherRoot $launcherRoot

        $context.Modules.Networking | Should -BeNullOrEmpty
        $context.ModuleStates.Networking.State | Should -Be 'DisabledByProfile'
        $context.ModuleStates.Networking.Reason | Should -Be 'ConfigurationDisabled'
        Get-Module Prime.Networking | Should -BeNullOrEmpty
    }

    It 'uses the context-owned wpeutil path for an explicit WinPE shutdown' {
        InModuleScope Prime.Bootstrap {
            Mock Test-Path { $true }
            Mock Invoke-PrimePowerAction {
                [pscustomobject]@{ ExitCode = 0; Output = @() }
            }
            $context = [pscustomobject]@{
                Environment = [pscustomobject]@{
                    IsWinPE = $true
                    Capabilities = [pscustomobject]@{
                        WpeUtilPath = 'X:\Windows\System32\wpeutil.exe'
                    }
                }
            }

            $result = Stop-PrimePlatform -Context $context

            $result.ExitCode | Should -Be 0
            Should -Invoke Invoke-PrimePowerAction -Times 1 -ParameterFilter {
                $WpeUtilPath -eq 'X:\Windows\System32\wpeutil.exe' -and $Action -eq 'Shutdown'
            }
        }
    }

    It 'guards reboot against non-WinPE missing utilities and native failures' {
        InModuleScope Prime.Bootstrap {
            Mock Test-Path {$true}
            Mock Invoke-PrimePowerAction {[pscustomobject]@{ExitCode=0;Output=@()}}
            $context=[pscustomobject]@{Environment=[pscustomobject]@{IsWinPE=$true;Capabilities=[pscustomobject]@{WpeUtilPath='X:\Windows\System32\wpeutil.exe'}}}
            [void](Stop-PrimePlatform -Context $context -Action Reboot)
            Should -Invoke Invoke-PrimePowerAction -Times 1 -Exactly -ParameterFilter {$Action -eq 'Reboot'}
            $context.Environment.IsWinPE=$false
            {Stop-PrimePlatform -Context $context -Action Shutdown} | Should -Throw '*active WinPE*'
            Should -Invoke Invoke-PrimePowerAction -Times 1 -Exactly
            $context.Environment.IsWinPE=$true
            Mock Test-Path {$false}
            {Stop-PrimePlatform -Context $context -Action Reboot} | Should -Throw '*usable wpeutil*'
            Mock Test-Path {$true}
            Mock Invoke-PrimePowerAction {[pscustomobject]@{ExitCode=5;Output=@('denied')}}
            {Stop-PrimePlatform -Context $context -Action Reboot} | Should -Throw '*Reboot failed*5*denied*'
        }
    }
    It 'runs a read-only module initializer in the background and returns its result' {
        InModuleScope Prime.Bootstrap -Parameters @{ Root = $root } {
            param($Root)
            $task = Start-PrimeBackgroundInitializer -PlatformRoot $Root `
                -Name 'DriverLoading' -RelativePath 'Drivers' `
                -Initializer 'Initialize-PrimeDriverLoading'
            $task | Should -Not -BeNullOrEmpty

            $inventory = Receive-PrimeBackgroundInitializer -Task $task
            $inventory.PSObject.Properties.Name | Should -Contain 'CapabilityState'
        }
    }

    It 'surfaces the initializer exception from a background task unchanged' {
        InModuleScope Prime.Bootstrap {
            $worker = [PowerShell]::Create()
            [void]$worker.AddScript({
                    $ErrorActionPreference = 'Stop'
                    throw 'driver inventory exploded'
                })
            $task = [pscustomobject]@{
                Worker = $worker; Handle = $worker.BeginInvoke()
            }

            { Receive-PrimeBackgroundInitializer -Task $task } |
                Should -Throw '*driver inventory exploded*'
        }
    }

    It 'falls back to inline initialization when the background module is missing' {
        InModuleScope Prime.Bootstrap -Parameters @{ Dir = $TestDrive } {
            param($Dir)
            Start-PrimeBackgroundInitializer -PlatformRoot $Dir `
                -Name 'DriverLoading' -RelativePath 'Drivers' `
                -Initializer 'Initialize-PrimeDriverLoading' |
                Should -BeNullOrEmpty
        }
    }
}
