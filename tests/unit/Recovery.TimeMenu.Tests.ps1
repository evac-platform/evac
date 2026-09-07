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
}
