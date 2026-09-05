#Requires -Version 5.1

Describe 'Recovery console host setup' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        . (Join-Path $root 'launcher/ConsoleHost.ps1')
    }

    It 'never blocks startup when native console access is unavailable' {
        Mock Add-Type { throw 'Native console API unavailable.' }

        { $script:result = Set-RecoveryConsoleMaximized } | Should -Not -Throw
        $script:result | Should -BeFalse
    }
}
