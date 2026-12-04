#Requires -Version 5.1

Describe 'Prime.Diagnostics' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path `
            $root `
            'src/Diagnostics/Prime.Diagnostics.psm1'
    }

    BeforeEach {
        Remove-Module Prime.Diagnostics -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
    }

    AfterEach {
        Remove-Module Prime.Diagnostics -ErrorAction SilentlyContinue
    }

    It 'normalizes computer-system information' {
        Mock -ModuleName Prime.Diagnostics `
            -CommandName Invoke-PrimeDiagnosticQuery `
            -ParameterFilter { $ClassName -eq 'Win32_ComputerSystem' } `
            -MockWith {
                [pscustomobject]@{
                    Manufacturer = 'Example'
                    Model = 'Workstation'
                    SystemType = 'x64-based PC'
                    TotalPhysicalMemory = [UInt64]8589934592
                    NumberOfProcessors = 1
                    NumberOfLogicalProcessors = 8
                }
            }

        $system = Get-PrimeComputerSystem

        $system.Manufacturer | Should -Be 'Example'
        $system.TotalMemoryBytes | Should -Be 8589934592
        $system.LogicalProcessors | Should -Be 8
    }

    It 'calculates installed and available memory without changing state' {
        Mock -ModuleName Prime.Diagnostics `
            -CommandName Invoke-PrimeDiagnosticQuery `
            -ParameterFilter { $ClassName -eq 'Win32_PhysicalMemory' } `
            -MockWith {
                @(
                    [pscustomobject]@{ Capacity = [UInt64]4294967296 }
                    [pscustomobject]@{ Capacity = [UInt64]4294967296 }
                )
            }
        Mock -ModuleName Prime.Diagnostics `
            -CommandName Invoke-PrimeDiagnosticQuery `
            -ParameterFilter { $ClassName -eq 'Win32_OperatingSystem' } `
            -MockWith {
                [pscustomobject]@{ FreePhysicalMemory = [UInt64]1048576 }
            }
        Mock -ModuleName Prime.Diagnostics `
            -CommandName Invoke-PrimeDiagnosticQuery `
            -ParameterFilter { $ClassName -eq 'Win32_ComputerSystem' } `
            -MockWith { @() }

        $memory = Get-PrimeMemorySummary

        $memory.InstalledBytes | Should -Be 8589934592
        $memory.AvailableBytes | Should -Be 1073741824
        $memory.ModuleCount | Should -Be 2
    }

    It 'degrades to an empty inventory when no provider is available' {
        Mock -ModuleName Prime.Diagnostics `
            -CommandName Get-PrimeDiagnosticProvider `
            -MockWith { $null }
        Mock -ModuleName Prime.Diagnostics `
            -CommandName Invoke-PrimeDiagnosticQuery `
            -MockWith { @() }

        $inventory = Initialize-PrimeDiagnostics

        $inventory.Provider | Should -BeNullOrEmpty
        $inventory.ComputerSystem | Should -BeNullOrEmpty
        $inventory.Processors.Count | Should -Be 0
        $inventory.Memory.InstalledBytes | Should -BeNullOrEmpty
        $inventory.Firmware | Should -BeNullOrEmpty
        $inventory.CommandStatus | Should -Be 'Succeeded'
        $inventory.CapabilityState | Should -Be 'Unavailable'
        $inventory.CapabilityReason | Should -Be 'InventoryProviderUnavailable'
    }

    It 'opens a separate plain PowerShell and waits so exit returns to the TUI' {
        Mock -ModuleName Prime.Diagnostics Test-Path { $true }
        Mock -ModuleName Prime.Diagnostics Start-Process {
            [pscustomobject]@{ Id = 4242; ExitCode = 0 }
        }

        $platformRoot = Join-Path $TestDrive 'EVAC'
        $context = [pscustomobject]@{
            PlatformRoot = $platformRoot
            SessionId = [Guid]::NewGuid()
            Environment = [pscustomobject]@{ Platform = 'WindowsPE' }
        }
        $result = Start-PrimeDiagnosticShell -PlatformContext $context

        $result.ProcessId | Should -Be 4242
        $result.ExitCode | Should -Be 0
        $result.ContextAvailable | Should -BeTrue
        $result.ContextMode | Should -Be 'FreshLauncherContext'
        $result.ReturnedToTui | Should -BeTrue
        $result.LauncherPath | Should -Match 'Start-Prime\.ps1'
        Should -Invoke -ModuleName Prime.Diagnostics Start-Process -Times 1 `
            -ParameterFilter {
                $FilePath -match 'powershell\.exe$' -and $PassThru -and $Wait -and
                    $ArgumentList -contains '-NoTui' -and
                    $WorkingDirectory -eq $platformRoot
            }
    }

    It 'opens the contextual taskbar shell without blocking its caller' {
        Mock -ModuleName Prime.Diagnostics Test-Path { $true }
        Mock -ModuleName Prime.Diagnostics Start-Process { [pscustomobject]@{ Id = 5252 } }
        $root = Join-Path $TestDrive 'EVAC'
        $context = [pscustomobject]@{ PlatformRoot = $root; SessionId = 'ScoutTaskbar' }
        $result = Start-PrimeDiagnosticShell -PlatformContext $context -NoWait
        $result.ProcessId | Should -Be 5252
        $result.ExitCode | Should -BeNullOrEmpty
        $result.ReturnedToTui | Should -BeFalse
        $result.ContextMode | Should -Be 'FreshLauncherContext'
        Should -Invoke -ModuleName Prime.Diagnostics Start-Process -Times 1 -Exactly -ParameterFilter {
            -not $Wait -and $ArgumentList -contains '-NoTui' -and $ArgumentList -contains '-NoExit' -and
                $WorkingDirectory -eq $root
        }
    }

    It 'opens Command Prompt and waits so exit returns to the TUI' {
        Mock -ModuleName Prime.Diagnostics Test-Path { $true }
        Mock -ModuleName Prime.Diagnostics Start-Process {
            [pscustomobject]@{ Id = 4343; ExitCode = 0 }
        }

        $platformRoot = Join-Path $TestDrive 'EVAC'
        $context = [pscustomobject]@{
            PlatformRoot = $platformRoot
            SessionId = [Guid]::NewGuid()
            Environment = [pscustomobject]@{ Platform = 'WindowsPE' }
        }
        $result = Start-PrimeDiagnosticCommandPrompt -PlatformContext $context

        $result.Shell | Should -BeExactly 'Command Prompt'
        $result.ProcessId | Should -Be 4343
        $result.ReturnCommand | Should -BeExactly 'exit'
        $result.ContextAvailable | Should -BeTrue
        $result.ContextVariables.EVAC_PLATFORM_ROOT |
            Should -BeExactly $platformRoot
        $result.ReturnedToTui | Should -BeTrue
        Should -Invoke -ModuleName Prime.Diagnostics Start-Process -Times 1 `
            -ParameterFilter {
                $FilePath -match 'cmd\.exe$' -and $PassThru -and $Wait -and
                    $ArgumentList -contains '/K'
            }
    }
}
