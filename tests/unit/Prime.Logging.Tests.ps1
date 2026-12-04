#Requires -Version 5.1

Describe 'Prime.Logging' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path $root 'src/Core/Logging/Prime.Logging.psm1'
    }

    BeforeEach {
        Remove-Module Prime.Logging -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
        $testRoot = Join-Path $TestDrive 'platform'
        [void] (New-Item -Path $testRoot -ItemType Directory -Force)
    }

    AfterEach {
        Remove-Module Prime.Logging -ErrorAction SilentlyContinue
    }

    It 'retains routine startup logs on disk while still showing warnings' {
        Mock -ModuleName Prime.Logging Write-Host {}
        $configuration = @{ Logging = @{ Path = (Join-Path $TestDrive 'startup.log') } }
        $state = Initialize-PrimeLogging -PlatformRoot $testRoot -Configuration $configuration
        Write-PrimeLog -Level Information -Message 'Storage ready' -NoConsole
        Write-PrimeLog -Level Warning -Message 'Limited networking' -NoConsole
        Should -Invoke -ModuleName Prime.Logging Write-Host -Times 1 -Exactly -ParameterFilter { $ForegroundColor -eq 'Yellow' }
        Get-Content -LiteralPath $state.LogPath -Raw | Should -Match 'Storage ready'
        Get-Content -LiteralPath $state.StructuredLogPath -Raw | Should -Match 'Limited networking'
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

        $state = Initialize-PrimeLogging `
            -PlatformRoot $testRoot `
            -Configuration $configuration

        Write-PrimeLog -Level Information -Message 'Platform started.'

        $state.Enabled | Should -BeTrue
        $state.MinimumLevel | Should -Be 'Debug'
        $state.LogPath | Should -Match 'Evac-\d{8}-\d{6}-\d+\.log$'
        $state.StructuredLogPath | Should -Match `
            'Evac-\d{8}-\d{6}-\d+\.jsonl$'
        Test-Path -LiteralPath $state.LogPath | Should -BeTrue
        Get-Content -LiteralPath $state.LogPath -Raw |
            Should -Match '\[INFORMATION\] Platform started\.'
    }

    It 'writes a versioned redacted JSON Lines event beside the text log' {
        $logPath = Join-Path $TestDrive 'structured.log'
        $configuration = @{ Logging = @{ Path = $logPath } }
        $state = Initialize-PrimeLogging `
            -PlatformRoot $testRoot `
            -Configuration $configuration
        $operationId = [Guid]::NewGuid()

        Write-PrimeLog `
            -Level Warning `
            -Component Storage `
            -OperationId $operationId `
            -Message 'token=do-not-record'

        $events = @(Get-Content -LiteralPath $state.StructuredLogPath |
                ForEach-Object { $_ | ConvertFrom-Json })
        $events.Count | Should -Be 1
        $events[0].SchemaId | Should -Be 'evac.log-event'
        $events[0].SchemaVersion | Should -Be '1.0'
        $events[0].Component | Should -Be 'Storage'
        $events[0].OperationId | Should -Be ([string]$operationId)
        $events[0].Message | Should -Be 'token=[REDACTED]'
    }

    It 'uses an exact configured log file path' {
        $logPath = Join-Path $TestDrive 'configured/recovery.log'
        $configuration = @{
            Logging = @{
                Path = $logPath
            }
        }

        $state = Initialize-PrimeLogging `
            -PlatformRoot $testRoot `
            -Configuration $configuration

        Write-PrimeLog -Level Warning -Message 'Example warning.'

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

        $state = Initialize-PrimeLogging `
            -PlatformRoot $testRoot `
            -Configuration $configuration

        Split-Path -Parent $state.LogPath |
            Should -Be (Join-Path $testRoot 'runtime-logs')
    }

    It 'uses the platform logs directory when no path is configured' {
        $configuration = @{
            Logging = @{}
        }

        $state = Initialize-PrimeLogging `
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

        [void] (Initialize-PrimeLogging `
                -PlatformRoot $testRoot `
                -Configuration $configuration)

        Write-PrimeLog -Level Information -Message 'Not recorded.'
        Write-PrimeLog -Level Error -Message 'Recorded.'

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

        $state = Initialize-PrimeLogging `
            -PlatformRoot $testRoot `
            -Configuration $configuration

        Write-PrimeLog -Level Error -Message 'Not recorded.'

        $state.Enabled | Should -BeFalse
        $state.LogPath | Should -BeNullOrEmpty
        $state.StructuredLogPath | Should -BeNullOrEmpty
        Test-Path -LiteralPath $configuration.Logging.Path | Should -BeFalse
    }

    It 'rejects an unsupported minimum level' {
        $configuration = @{
            Logging = @{
                MinimumLevel = 'Verbose'
            }
        }

        {
            Initialize-PrimeLogging `
                -PlatformRoot $testRoot `
                -Configuration $configuration
        } | Should -Throw "*Unsupported recovery log minimum level 'Verbose'*"
    }

    It 'requires initialization before writing' {
        {
            Write-PrimeLog -Level Information -Message 'Too early.'
        } | Should -Throw '*has not been initialized*'
    }

    It 'keeps embedded newlines within a single log event' {
        $logPath = Join-Path $TestDrive 'single-line.log'
        $configuration = @{
            Logging = @{
                Path = $logPath
            }
        }

        [void] (Initialize-PrimeLogging `
                -PlatformRoot $testRoot `
                -Configuration $configuration)

        Write-PrimeLog -Level Information -Message "First`r`nSecond"

        $lines = @(Get-Content -LiteralPath $logPath)
        $lines.Count | Should -Be 1
        $lines[0] | Should -Match 'First\\r\\nSecond$'
    }

    It 'redacts common secret and recovery-key patterns' {
        $logPath = Join-Path $TestDrive 'redacted.log'
        $configuration = @{
            Logging = @{
                Path = $logPath
            }
        }

        [void] (Initialize-PrimeLogging `
                -PlatformRoot $testRoot `
                -Configuration $configuration)

        $recoveryKey = '111111-222222-333333-444444-555555-666666-777777-888888'
        Write-PrimeLog `
            -Level Error `
            -Message "password=hunter2 Authorization: Bearer abc123 key=$recoveryKey"

        $content = Get-Content -LiteralPath $logPath -Raw
        $content | Should -Not -Match 'hunter2|abc123|111111-222222'
        $content | Should -Match 'password=\[REDACTED\]'
        $content | Should -Match 'Authorization: \[REDACTED\]'
        $content | Should -Match '\[REDACTED RECOVERY KEY\]'
    }
}
