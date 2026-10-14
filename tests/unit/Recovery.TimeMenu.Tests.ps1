Describe 'Recovery Time menu' {
    BeforeAll {
        Import-Module "$PSScriptRoot/../../src/Tui/Recovery.Tui.psd1" -Force
    }
    It 'does not execute a manual correction when the technician cancels confirmation' {
        InModuleScope Recovery.Tui {
            Import-Module (Join-Path $PSScriptRoot '../../src/Core/Time/Recovery.Time.psd1') -ErrorAction Stop
            Mock Get-RecoveryTimeStatus { [pscustomobject]@{ RuntimeLocalTime=[DateTime]'2026-09-07T12:00:00' } }
            Mock New-RecoveryManualTimeCorrectionPlan { [pscustomobject]@{ RequiredConfirmation='SET TIME example' } }
            Mock Set-RecoveryManualTime { throw 'Must not execute' }
            $script:answers = [Collections.Generic.Queue[string]]::new()
            @('1','2026-09-08','','6') | ForEach-Object { $script:answers.Enqueue($_) }
            Mock Read-Host { $script:answers.Dequeue() }
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{})
            Invoke-RecoveryTuiTimeMenu $state | Out-Null
            Should -Invoke Set-RecoveryManualTime -Times 0
        }
    }
    It 'requests explicit network synchronization and displays its failure detail' {
        InModuleScope Recovery.Tui {
            Mock Get-RecoveryTimeStatus { [pscustomobject]@{} }
            Mock Initialize-RecoveryTime { [pscustomobject]@{
                SynchronizationSucceeded=$false; SynchronizationDetail='No SNTP provider: timeout'
            } }
            Mock Write-Host {}
            $script:timeAnswers=[Collections.Generic.Queue[string]]::new()
            @('4','6') | ForEach-Object { $script:timeAnswers.Enqueue($_) }
            Mock Read-Host { $script:timeAnswers.Dequeue() }
            $state=New-RecoveryTuiState -PlatformContext ([pscustomobject]@{})
            Invoke-RecoveryTuiTimeMenu $state | Out-Null
            Should -Invoke Initialize-RecoveryTime -Times 1 -ParameterFilter { $Force -and $SynchronizeFromNetwork }
            Should -Invoke Write-Host -Times 1 -ParameterFilter { $Object -match 'Network time sync: Failed.*timeout' }
            $state.PlatformContext.Time.SynchronizationSucceeded | Should -BeFalse
        }
    }
}
