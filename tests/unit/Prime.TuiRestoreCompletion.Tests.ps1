#Requires -Version 5.1
Describe 'Restore completion choices' {
    BeforeAll {Import-Module (Join-Path $PSScriptRoot '../../src/Tui/Prime.Tui.psd1') -Force}
    It 'uses one confirmation and accepts either case: <Answer>' -ForEach @(
        @{Answer='Y';Action='Stay'},@{Answer='y';Action='Stay'},@{Answer='YES';Action='Stay'},
        @{Answer='R';Action='Reboot'},@{Answer='r';Action='Reboot'},@{Answer='ReBoot';Action='Reboot'},
        @{Answer='S';Action='Shutdown'},@{Answer='s';Action='Shutdown'},@{Answer='ShUtDoWn';Action='Shutdown'}
    ) {
        InModuleScope Prime.Tui -Parameters @{Answer=$Answer;Action=$Action} {
            param($Answer,$Action)
            Mock Write-Host {}
            Mock Read-Host {$Answer}
            $result=Read-PrimeTuiRestoreConfirmation -Prompt 'Restore this disk'
            $result.Confirmed | Should -BeTrue
            $result.CompletionAction | Should -Be $Action
            Should -Invoke Read-Host -Times 1 -Exactly
        }
    }
    It 'cancels rather than choosing a power action for <Answer>' -ForEach @(@{Answer=''},@{Answer='no'},@{Answer='anything'},@{Answer='1'}) {
        InModuleScope Prime.Tui -Parameters @{Answer=$Answer} {
            param($Answer)
            Mock Write-Host {}
            Mock Read-Host {$Answer}
            $result=Read-PrimeTuiRestoreConfirmation -Prompt 'Restore this disk'
            $result.Confirmed | Should -BeFalse
            $result.CompletionAction | Should -Be Stay
        }
    }
    It 'queues only an explicitly selected action after verified WinPE success' -ForEach @(@{Action='Reboot'},@{Action='Shutdown'}) {
        InModuleScope Prime.Tui -Parameters @{Action=$Action} {
            param($Action)
            $state=New-PrimeTuiState -PlatformContext ([pscustomobject]@{Environment=[pscustomobject]@{IsWinPE=$true}})
            $state.CurrentViewModel=[pscustomobject]@{Lines=@('Verified')}
            Set-PrimeTuiRestoreCompletion -State $state -CompletionAction $Action -Verified $false
            $state.IsRunning | Should -BeTrue
            $state.ExitAction | Should -BeNullOrEmpty
            Set-PrimeTuiRestoreCompletion -State $state -CompletionAction Stay -Verified $true
            $state.IsRunning | Should -BeTrue
            Set-PrimeTuiRestoreCompletion -State $state -CompletionAction $Action -Verified $true
            $state.IsRunning | Should -BeFalse
            $state.ExitAction | Should -Be $Action
        }
    }
    It 'does not request power changes outside a confirmed WinPE context' {
        InModuleScope Prime.Tui {
            $state=New-PrimeTuiState -PlatformContext ([pscustomobject]@{})
            $state.CurrentViewModel=[pscustomobject]@{Lines=@('Verified')}
            Set-PrimeTuiRestoreCompletion -State $state -CompletionAction Reboot -Verified $true
            $state.IsRunning | Should -BeTrue
            $state.ExitAction | Should -BeNullOrEmpty
        }
    }
}
