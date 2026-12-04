#Requires -Version 5.1

Describe 'Recovery console host setup' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        . (Join-Path $root 'launcher/ConsoleHost.ps1')
    }

    It 'sets the startup window title to EVAC Prime' {
        $raw = [pscustomobject]@{ WindowTitle = 'Windows PowerShell' }
        Set-PrimeConsoleTitle -HostUI ([pscustomobject]@{ RawUI = $raw })
        $raw.WindowTitle | Should -BeExactly 'EVAC Prime'
    }

    It 'does not block startup if the host has no console title support' {
        $raw = [pscustomobject]@{}
        $raw | Add-Member -MemberType ScriptProperty -Name WindowTitle -Value { '' } -SecondValue { throw 'Unsupported host' }
        { Set-PrimeConsoleTitle -HostUI ([pscustomobject]@{ RawUI = $raw }) -ErrorAction Stop } | Should -Not -Throw
        { Set-PrimeConsoleTitle -HostUI $null -ErrorAction Stop } | Should -Not -Throw
    }

    It 'never blocks startup when native console access is unavailable' {
        Mock Add-Type { throw 'Native console API unavailable.' }

        { $script:result = Set-PrimeConsoleMaximized } | Should -Not -Throw
        $script:result | Should -BeFalse
    }
}
