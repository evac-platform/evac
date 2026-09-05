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
            'images', 'capture', 'deploy', 'boot-repair', 'tools'
        )
        @($state.Pages | Where-Object Wired).Id | Should -Be @(
            'home', 'storage', 'network', 'diagnostics', 'providers'
        )
        $state.PSObject.Properties.Name | Should -Not -Contain 'Plan'
        $state.PSObject.Properties.Name | Should -Not -Contain 'Challenge'
        $state.PSObject.Properties.Name | Should -Not -Contain 'ConfirmationText'
    }

    It 'wraps keyboard selection and opens explicit placeholder destinations' {
        $state = New-RecoveryTuiState -PlatformContext (New-TestTuiContext)

        [void](Move-RecoveryTuiSelection -State $state -Direction -1)
        $state.SelectedIndex | Should -Be 9
        [void](Invoke-RecoveryTuiAction -State $state -Action Open)

        $state.CurrentPageId | Should -Be 'tools'
        $state.CurrentViewModel.Status | Should -Be 'NotWired'
        $state.CurrentViewModel.Lines | Should -Contain `
            'This destination is not yet wired to a workflow.'
        [void](Invoke-RecoveryTuiAction -State $state -Action Home)
        $state.CurrentPageId | Should -Be 'home'
        [void](Invoke-RecoveryTuiAction -State $state -Action Quit)
        $state.IsRunning | Should -BeFalse
    }

    It 'dispatches a functional page only through the command layer' {
        Mock -ModuleName Recovery.Tui Invoke-RecoveryCommand {
            [pscustomobject]@{
                Status = 'Succeeded'
                Data = [pscustomobject]@{ DiskCount = 2 }
            }
        }
        $state = New-RecoveryTuiState -PlatformContext (New-TestTuiContext)

        [void](Set-RecoveryTuiPage -State $state -PageId storage)

        $state.CurrentViewModel.Status | Should -Be 'Succeeded'
        $state.CurrentViewModel.Lines | Should -Contain 'DiskCount: 2'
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
