#Requires -Version 5.1

Describe 'Recovery.Bootstrap' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path `
            $root `
            'src/Bootstrap/Recovery.Bootstrap.psm1'
    }

    BeforeEach {
        foreach ($moduleName in @(
                'Recovery.Bootstrap'
                'Recovery.Environment'
                'Recovery.Logging'
                'Recovery.Networking'
                'Recovery.Storage'
                'Recovery.Time'
            )) {
            Remove-Module $moduleName -ErrorAction SilentlyContinue
        }

        Import-Module $modulePath -Force
    }

    AfterEach {
        foreach ($moduleName in @(
                'Recovery.Bootstrap'
                'Recovery.Environment'
                'Recovery.Logging'
                'Recovery.Networking'
                'Recovery.Storage'
                'Recovery.Time'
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
    SchemaId = 'winpe-recovery.platform-config'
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
        Mock -ModuleName Recovery.Bootstrap Get-RecoveryRuntimeBuildIdentity {
            [pscustomobject]@{
                SchemaId = 'winpe-recovery.runtime-build'
                PlatformVersion = '0.1.0'
                GitCommit = ('a' * 40)
            }
        }

        $contexts = @(Start-RecoveryPlatform `
                -PlatformRoot $root `
                -LauncherRoot $launcherRoot)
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

        Import-Module (Join-Path $root 'src/Commands/Recovery.Commands.psd1') -Force
        $status = Invoke-RecoveryCommand -Name platform.status -Context $context
        $status.Status | Should -Be 'Succeeded'
    }

    It 'rejects an invalid embedded runtime build identity' {
        $platformRoot = Join-Path $TestDrive 'invalid-identity'
        [void][IO.Directory]::CreateDirectory($platformRoot)
        [IO.File]::WriteAllText(
            (Join-Path $platformRoot 'build-provenance.json'),
            '{"SchemaId":"wrong"}'
        )

        InModuleScope Recovery.Bootstrap -Parameters @{
            TestPlatformRoot = $platformRoot
        } {
            param($TestPlatformRoot)
            {
                Get-RecoveryRuntimeBuildIdentity `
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
    SchemaId = 'winpe-recovery.platform-config'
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

        $context = Start-RecoveryPlatform `
            -PlatformRoot $root `
            -LauncherRoot $launcherRoot

        $context.Modules.Networking | Should -BeNullOrEmpty
        $context.ModuleStates.Networking.State | Should -Be 'DisabledByProfile'
        $context.ModuleStates.Networking.Reason | Should -Be 'ConfigurationDisabled'
        Get-Module Recovery.Networking | Should -BeNullOrEmpty
    }

    It 'uses the context-owned wpeutil path for an explicit WinPE shutdown' {
        InModuleScope Recovery.Bootstrap {
            Mock Test-Path { $true }
            Mock Invoke-RecoveryShutdown {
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

            $result = Stop-RecoveryPlatform -Context $context

            $result.ExitCode | Should -Be 0
            Should -Invoke Invoke-RecoveryShutdown -Times 1 -ParameterFilter {
                $WpeUtilPath -eq 'X:\Windows\System32\wpeutil.exe'
            }
        }
    }

    It 'runs a read-only module initializer in the background and returns its result' {
        InModuleScope Recovery.Bootstrap -Parameters @{ Root = $root } {
            param($Root)
            $task = Start-RecoveryBackgroundInitializer -PlatformRoot $Root `
                -Name 'DriverLoading' -RelativePath 'Drivers' `
                -Initializer 'Initialize-RecoveryDriverLoading'
            $task | Should -Not -BeNullOrEmpty

            $inventory = Receive-RecoveryBackgroundInitializer -Task $task
            $inventory.PSObject.Properties.Name | Should -Contain 'CapabilityState'
        }
    }

    It 'surfaces the initializer exception from a background task unchanged' {
        InModuleScope Recovery.Bootstrap {
            $worker = [PowerShell]::Create()
            [void]$worker.AddScript({
                    $ErrorActionPreference = 'Stop'
                    throw 'driver inventory exploded'
                })
            $task = [pscustomobject]@{
                Worker = $worker; Handle = $worker.BeginInvoke()
            }

            { Receive-RecoveryBackgroundInitializer -Task $task } |
                Should -Throw '*driver inventory exploded*'
        }
    }

    It 'falls back to inline initialization when the background module is missing' {
        InModuleScope Recovery.Bootstrap -Parameters @{ Dir = $TestDrive } {
            param($Dir)
            Start-RecoveryBackgroundInitializer -PlatformRoot $Dir `
                -Name 'DriverLoading' -RelativePath 'Drivers' `
                -Initializer 'Initialize-RecoveryDriverLoading' |
                Should -BeNullOrEmpty
        }
    }
}
