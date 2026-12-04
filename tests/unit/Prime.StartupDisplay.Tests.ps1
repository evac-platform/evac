#Requires -Version 5.1
Describe 'Scout startup display' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '../../launcher/StartupDisplay.ps1')
    }

    It 'shows completed milestones rather than a time estimate' {
        $begin = @(Format-PrimeStartupStep -Completed 0 -Total 9 -Label 'Preparing' -Width 55)
        $mid = @(Format-PrimeStartupStep -Completed 5 -Total 9 -Label 'Drivers' -Width 55)
        $end = @(Format-PrimeStartupStep -Completed 9 -Total 9 -Label 'Ready' -Width 55)
        $begin[0] | Should -Match '^\[-{32}\] 0/9'
        $mid[0] | Should -Match '^\[#{17}-{15}\] 5/9'
        $end[0] | Should -Match '^\[#{32}\] 9/9'
        $mid[1].Trim() | Should -Be 'Drivers'
    }

    It 'keeps the swappable logo ASCII and narrow enough for a standard console' {
        $logo = @(Get-Content -LiteralPath (Join-Path $PSScriptRoot '../../launcher/StartupLogo.txt'))
        $logo.Count | Should -BeGreaterThan 15
        ($logo -join '') | Should -Match '^[ #+]+$'
        ($logo | Measure-Object -Property Length -Maximum).Maximum | Should -BeLessOrEqual 60
    }

    It 'uses the larger detailed ASCII logo if both dimensions fit' {
        $logo = Get-PrimeStartupLogo -Width 64 -Height 34
        $logo.Width | Should -Be 64
        $logo.Lines.Count | Should -Be 30
        ($logo.Lines -join '') | Should -Match '^[ .:#+]+$'
    }

    It 'keeps the compact logo when short or narrow' {
        (Get-PrimeStartupLogo -Width 78 -Height 25).Lines.Count | Should -Be 20
        (Get-PrimeStartupLogo -Width 63 -Height 34).Lines.Count | Should -Be 20
        (Get-PrimeStartupLogo -Width 39 -Height 35) | Should -BeNullOrEmpty
        (Get-PrimeStartupLogo -Width 78 -Height 23) | Should -BeNullOrEmpty
    }

    It 'does not wait or read keys in any startup display function' {
        $source = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../../launcher/StartupDisplay.ps1') -Raw
        $source | Should -Not -Match '\b(Start-Sleep|Read-Host|ReadKey)\b'
    }
}
