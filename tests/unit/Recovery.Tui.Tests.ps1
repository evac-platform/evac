#Requires -Version 5.1

Describe 'Recovery.Tui' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Tui/Recovery.Tui.psd1') -Force

        function New-TestTuiContext {
            [pscustomobject]@{
                ContextVersion = '1.0'
                SessionId = [Guid]::NewGuid()
                PlatformRoot = [string]$root
                Configuration = @{}
                Environment = [pscustomobject]@{ IsWinPE = $false }
                Storage = @()
                Networking = @()
                Diagnostics = @()
                Providers = @()
                Modules = [pscustomobject]@{}
            }
        }
    }

    It 'defines the complete minimal navigation shell and no workflow custody' {
        $state = New-RecoveryTuiState -PlatformContext (New-TestTuiContext)

        $state.Pages.Id | Should -Be @(
            'home', 'storage', 'network', 'diagnostics', 'providers',
            'images', 'capture', 'deploy', 'boot-repair', 'analytics', 'tools'
        )
        @($state.Pages | Where-Object Wired).Id | Should -Be @(
            'home', 'storage', 'network', 'diagnostics', 'providers',
            'analytics', 'tools'
        )
        $state.PSObject.Properties.Name | Should -Not -Contain 'Plan'
        $state.PSObject.Properties.Name | Should -Not -Contain 'Challenge'
        $state.PSObject.Properties.Name | Should -Not -Contain 'ConfirmationText'
    }

    It 'opens explicit placeholder destinations without workflow custody' {
        $state = New-RecoveryTuiState -PlatformContext (New-TestTuiContext)
        $state.SelectedIndex = 5
        [void](Invoke-RecoveryTuiAction -State $state -Action Open)

        $state.CurrentPageId | Should -Be 'images'
        $state.CurrentViewModel.Status | Should -Be 'NotWired'
        $state.CurrentViewModel.Lines | Should -Contain `
            'This destination is not yet wired to a workflow.'
        [void](Invoke-RecoveryTuiAction -State $state -Action Home)
        $state.CurrentPageId | Should -Be 'home'
        [void](Invoke-RecoveryTuiAction -State $state -Action Quit)
        $state.IsRunning | Should -BeFalse
    }

    It 'opens the diagnostic shell only through its command-layer page' {
        Mock -ModuleName Recovery.Tui Invoke-RecoveryCommand {
            [pscustomobject]@{ Status='Succeeded'; Data=[pscustomobject]@{ ProcessId=4242; ContextInherited=$false } }
        }
        $state = New-RecoveryTuiState -PlatformContext (New-TestTuiContext)
        [void](Set-RecoveryTuiPage -State $state -PageId tools)
        $state.CurrentViewModel.Status | Should -Be 'Succeeded'
        $state.CurrentViewModel.Lines -join ' ' | Should -Match 'ProcessId: 4242'
        Should -Invoke -ModuleName Recovery.Tui Invoke-RecoveryCommand -Times 1 `
            -ParameterFilter { $Name -eq 'platform.diagnostic-shell' }
    }

    It 'dumps analytics through command-layer destination discovery and an explicit selection' {
        InModuleScope Recovery.Tui {
            Mock Read-Host { '1' }
            Mock Invoke-RecoveryCommand {
                if ($Name -eq 'analytics.destinations') {
                    return [pscustomobject]@{
                        Status = 'Succeeded'
                        Data = [pscustomobject]@{ Candidates = @([pscustomobject]@{
                                    SuggestedDirectory = 'E:\RecoveryAnalytics'
                                }) }
                    }
                }
                [pscustomobject]@{
                    Status = 'Succeeded'
                    Data = [pscustomobject]@{ Evidence = [pscustomobject]@{
                            JsonPath='E:\RecoveryAnalytics\dump.json'
                            TextPath='E:\RecoveryAnalytics\dump.txt'
                            DiscoveryJsonPath='E:\RecoveryAnalytics\discovery.json'
                        } }
                }
            }
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{
                    ContextVersion='1.0'; SessionId=[Guid]::NewGuid()
                })

            [void](Invoke-RecoveryTuiAnalyticsDump -State $state)

            $state.CurrentViewModel.Status | Should -Be 'Succeeded'
            $state.CurrentViewModel.Lines -join ' ' | Should -Match 'dump\.json'
            Should -Invoke Invoke-RecoveryCommand -Times 1 -ParameterFilter {
                $Name -eq 'analytics.dump' -and
                $Parameters.EvidenceDirectory -eq 'E:\RecoveryAnalytics'
            }
        }
    }

    It 'dispatches a functional page only through the command layer' {
        Mock -ModuleName Recovery.Tui Invoke-RecoveryCommand {
            [pscustomobject]@{
                Status = 'Succeeded'
                Data = [pscustomobject]@{
                    DetectedAtUtc = [DateTime]'2026-09-06T04:34:17Z'
                    Disks = @([pscustomobject]@{ DiskNumber=4; BusType='USB'; SizeBytes=[UInt64]250047627264; PartitionStyle='MBR'; FriendlyName='USB SanDisk 3.2Gen1'; HealthStatus='Healthy'; OperationalStatus=@('Online'); IdentityKind='UniqueId'; StableId='USBSTOR\second'; SerialNumber='0901'; SafetyFlags=@() })
                    Partitions = @([pscustomobject]@{ DiskNumber=4; PartitionNumber=1; AccessPaths=@('I:\'); FileSystem='exFAT'; SizeBytes=[UInt64]250013024256; SizeRemainingBytes=[UInt64]223587467264; VolumeHealthStatus='Warning'; VolumeOperationalStatus=@('Full Repair Needed'); StableId=$null; SafetyFlags=@('MissingStableIdentity','VolumeHealthNotHealthy') })
                }
            }
        }
        $state = New-RecoveryTuiState -PlatformContext (New-TestTuiContext)

        [void](Set-RecoveryTuiPage -State $state -PageId storage)

        $state.CurrentViewModel.Status | Should -Be 'Succeeded'
        $state.CurrentViewModel.Lines -join "`n" | Should -Match 'D4\s+USB.*SanDisk'
        $state.CurrentViewModel.Lines -join "`n" | Should -Match 'P1 I:\\ exFAT.*Full Repair Needed'
        $state.CurrentViewModel.Lines -join "`n" | Should -Match 'USBSTOR\\second'
        Should -Invoke -ModuleName Recovery.Tui Invoke-RecoveryCommand `
            -Times 1 -ParameterFilter {
                $Name -eq 'storage.inventory' -and $Context -eq $state.PlatformContext
            }
    }

    It 'renders a fixed-width ASCII-only screen without a console' {
        $state = New-RecoveryTuiState -PlatformContext (New-TestTuiContext)
        $state.CurrentViewModel = [pscustomobject]@{
            Title = 'Home / Platform Status'
            Status = 'Succeeded'
            Lines = @('Session is ready.')
        }

        $screen = @(Format-RecoveryTuiScreen -State $state -Width 60)

        $screen[0].Length | Should -Be 60
        $screen -join "`n" | Should -Match 'WinPE Recovery Platform'
        $screen -join "`n" | Should -Match '>\s+1\. Home / Platform Status'
        $screen -join "`n" | Should -Match 'Session is ready\.'
        $screen -join "`n" | Should -Not -Match '[^\x00-\x7F]'
    }

    It 'normalizes PowerShell host KeyInfo without casting it to ConsoleKeyInfo' {
        InModuleScope Recovery.Tui {
            $up = New-Object System.Management.Automation.Host.KeyInfo(
                38,
                [char]0,
                [System.Management.Automation.Host.ControlKeyStates]0,
                $true
            )
            $digit = New-Object System.Management.Automation.Host.KeyInfo(
                49,
                [char]'1',
                [System.Management.Automation.Host.ControlKeyStates]0,
                $true
            )

            ConvertFrom-RecoveryTuiKey -KeyInfo $up | Should -Be 'Up'
            ConvertFrom-RecoveryTuiKey -KeyInfo $digit | Should -Be '1'
        }
    }

    It 'continues to normalize ConsoleKeyInfo input' {
        InModuleScope Recovery.Tui {
            $key = New-Object ConsoleKeyInfo(
                [char]'q',
                [ConsoleKey]::Q,
                $false,
                $false,
                $false
            )

            ConvertFrom-RecoveryTuiKey -KeyInfo $key | Should -Be 'Quit'
        }
    }

    It 'keeps native and destructive tools outside the presentation module' {
        $tokens = $null
        $parseErrors = $null
        $commands = @()
        Get-ChildItem (Join-Path $root 'src/Tui') -Filter '*.ps*1' |
            ForEach-Object {
                $ast = [Management.Automation.Language.Parser]::ParseFile(
                    $_.FullName,
                    [ref]$tokens,
                    [ref]$parseErrors
                )
                $commands += @($ast.FindAll(
                        {
                            param($node)
                            $node -is [Management.Automation.Language.CommandAst]
                        },
                        $true
                    ) | ForEach-Object { $_.GetCommandName() })
            }
        $parseErrors.Count | Should -Be 0
        foreach ($forbidden in @(
                'bcdboot', 'bcdedit', 'Clear-Disk', 'dism', 'diskpart',
                'Format-Volume', 'Get-Disk', 'Get-Partition', 'Get-Volume',
                'Initialize-Disk', 'New-Partition', 'Remove-Partition'
            )) {
            $commands | Should -Not -Contain $forbidden
        }
    }
}
