#Requires -Version 5.1

Describe 'Recovery.Logging' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path $root 'modules/Logging/Recovery.Logging.psm1'
    }

    BeforeEach {
        Remove-Module Recovery.Logging -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
        $testRoot = Join-Path $TestDrive 'platform'
        [void] (New-Item -Path $testRoot -ItemType Directory -Force)
    }

    AfterEach {
        Remove-Module Recovery.Logging -ErrorAction SilentlyContinue
    }

    It 'creates a timestamped log in the configured directory' {
        $logDirectory = Join-Path $TestDrive 'configured-logs'
        $configuration = @{
            Logging = @{
                Enabled = $true
                Path = $logDirectory
                MinimumLevel = 'Debug'
            }
        }

        $state = Initialize-RecoveryLogging `
            -PlatformRoot $testRoot `
            -Configuration $configuration

        Write-RecoveryLog -Level Information -Message 'Platform started.'

        $state.Enabled | Should -BeTrue
        $state.MinimumLevel | Should -Be 'Debug'
        $state.LogPath | Should -Match 'Recovery-\d{8}-\d{6}-\d+\.log$'
        Test-Path -LiteralPath $state.LogPath | Should -BeTrue
        Get-Content -LiteralPath $state.LogPath -Raw |
            Should -Match '\[INFORMATION\] Platform started\.'
    }

    It 'uses an exact configured log file path' {
        $logPath = Join-Path $TestDrive 'configured/recovery.log'
        $configuration = @{
            Logging = @{
                Path = $logPath
            }
        }

        $state = Initialize-RecoveryLogging `
            -PlatformRoot $testRoot `
            -Configuration $configuration

        Write-RecoveryLog -Level Warning -Message 'Example warning.'

        $state.LogPath | Should -Be $logPath
        Get-Content -LiteralPath $logPath -Raw |
            Should -Match '\[WARNING\] Example warning\.'
    }

    It 'resolves a relative configured path from the platform root' {
        $configuration = @{
            Logging = @{
                Path = 'runtime-logs'
            }
        }

        $state = Initialize-RecoveryLogging `
            -PlatformRoot $testRoot `
            -Configuration $configuration

        Split-Path -Parent $state.LogPath |
            Should -Be (Join-Path $testRoot 'runtime-logs')
    }

    It 'uses the platform logs directory when no path is configured' {
        $configuration = @{
            Logging = @{}
        }

        $state = Initialize-RecoveryLogging `
            -PlatformRoot $testRoot `
            -Configuration $configuration

        Split-Path -Parent $state.LogPath |
            Should -Be (Join-Path $testRoot 'logs')
    }

    It 'filters messages below the configured minimum level' {
        $logPath = Join-Path $TestDrive 'filtered.log'
        $configuration = @{
            Logging = @{
                Path = $logPath
                MinimumLevel = 'Warning'
            }
        }

        [void] (Initialize-RecoveryLogging `
                -PlatformRoot $testRoot `
                -Configuration $configuration)

        Write-RecoveryLog -Level Information -Message 'Not recorded.'
        Write-RecoveryLog -Level Error -Message 'Recorded.'

        $content = Get-Content -LiteralPath $logPath -Raw
        $content | Should -Not -Match 'Not recorded\.'
        $content | Should -Match '\[ERROR\] Recorded\.'
    }

    It 'does not create a log when logging is disabled' {
        $configuration = @{
            Logging = @{
                Enabled = $false
                Path = (Join-Path $TestDrive 'disabled.log')
            }
        }

        $state = Initialize-RecoveryLogging `
            -PlatformRoot $testRoot `
            -Configuration $configuration

        Write-RecoveryLog -Level Error -Message 'Not recorded.'

        $state.Enabled | Should -BeFalse
        $state.LogPath | Should -BeNullOrEmpty
        Test-Path -LiteralPath $configuration.Logging.Path | Should -BeFalse
    }

    It 'rejects an unsupported minimum level' {
        $configuration = @{
            Logging = @{
                MinimumLevel = 'Verbose'
            }
        }

        {
            Initialize-RecoveryLogging `
                -PlatformRoot $testRoot `
                -Configuration $configuration
        } | Should -Throw "*Unsupported recovery log minimum level 'Verbose'*"
    }

    It 'requires initialization before writing' {
        {
            Write-RecoveryLog -Level Information -Message 'Too early.'
        } | Should -Throw '*has not been initialized*'
    }

    It 'keeps embedded newlines within a single log event' {
        $logPath = Join-Path $TestDrive 'single-line.log'
        $configuration = @{
            Logging = @{
                Path = $logPath
            }
        }

        [void] (Initialize-RecoveryLogging `
                -PlatformRoot $testRoot `
                -Configuration $configuration)

        Write-RecoveryLog -Level Information -Message "First`r`nSecond"

        $lines = @(Get-Content -LiteralPath $logPath)
        $lines.Count | Should -Be 1
        $lines[0] | Should -Match 'First\\r\\nSecond$'
    }
}
