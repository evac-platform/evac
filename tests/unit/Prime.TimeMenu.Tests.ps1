Describe 'Recovery Time menu' {
    BeforeAll {
        Import-Module "$PSScriptRoot/../../src/Tui/Prime.Tui.psd1" -Force
    }
    It 'does not execute a manual correction when the technician cancels confirmation' {
        InModuleScope Prime.Tui {
            Import-Module (Join-Path $PSScriptRoot '../../src/Core/Time/Prime.Time.psd1') -ErrorAction Stop
            Mock Get-PrimeTimeStatus { [pscustomobject]@{ RuntimeLocalTime=[DateTime]'2026-09-07T12:00:00' } }
            Mock New-PrimeManualTimeCorrectionPlan { [pscustomobject]@{ RequiredConfirmation='SET TIME example' } }
            Mock Set-PrimeManualTime { throw 'Must not execute' }
            $script:answers = [Collections.Generic.Queue[string]]::new()
            @('1','2026-09-08','','6') | ForEach-Object { $script:answers.Enqueue($_) }
            Mock Read-Host { $script:answers.Dequeue() }
            $state = New-PrimeTuiState -PlatformContext ([pscustomobject]@{})
            Invoke-PrimeTuiTimeMenu $state | Out-Null
            Should -Invoke Set-PrimeManualTime -Times 0
        }
    }
    It 'requests explicit network synchronization and displays its failure detail' {
        InModuleScope Prime.Tui {
            Mock Get-PrimeTimeStatus { [pscustomobject]@{} }
            Mock Initialize-PrimeTime { [pscustomobject]@{
                SynchronizationSucceeded=$false; SynchronizationDetail='No SNTP provider: timeout'
            } }
            Mock Write-Host {}
            $script:timeAnswers=[Collections.Generic.Queue[string]]::new()
            @('4','6') | ForEach-Object { $script:timeAnswers.Enqueue($_) }
            Mock Read-Host { $script:timeAnswers.Dequeue() }
            $state=New-PrimeTuiState -PlatformContext ([pscustomobject]@{})
            Invoke-PrimeTuiTimeMenu $state | Out-Null
            Should -Invoke Initialize-PrimeTime -Times 1 -ParameterFilter { $Force -and $SynchronizeFromNetwork }
            Should -Invoke Write-Host -Times 1 -ParameterFilter { $Object -match 'Network time sync: Failed.*timeout' }
            $state.PlatformContext.Time.SynchronizationSucceeded | Should -BeFalse
        }
    }
}
