#Requires -Version 5.1

Describe 'Recovery.Environment' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path `
            $root `
            'modules/Environment/Recovery.Environment.psm1'
    }

    BeforeEach {
        Remove-Module Recovery.Environment -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
    }

    AfterEach {
        Remove-Module Recovery.Environment -ErrorAction SilentlyContinue
    }

    It 'returns a normalized environment record' {
        $environment = Get-RecoveryEnvironment

        $environment.Platform |
            Should -BeIn @('NonWindows', 'Windows', 'WindowsPE')
        $environment.PowerShellVersion |
            Should -Be $PSVersionTable.PSVersion.ToString()
        $environment.OperatingSystemArchitecture | Should -Not -BeNullOrEmpty
        $environment.ProcessArchitecture | Should -Not -BeNullOrEmpty
        $environment.TemporaryPath | Should -Not -BeNullOrEmpty
        $environment.Capabilities | Should -Not -BeNullOrEmpty
    }

    It 'uses the MiniNT marker to detect Windows PE' {
        Mock -ModuleName Recovery.Environment `
            -CommandName Test-RecoveryWindowsPlatform `
            -MockWith { $true }
        Mock -ModuleName Recovery.Environment `
            -CommandName Test-RecoveryRegistryPath `
            -ParameterFilter {
                $LiteralPath -eq `
                    'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT'
            } `
            -MockWith { $true }

        Test-RecoveryWinPE | Should -BeTrue
    }

    It 'does not probe the registry on non-Windows hosts' {
        Mock -ModuleName Recovery.Environment `
            -CommandName Test-RecoveryWindowsPlatform `
            -MockWith { $false }
        Mock -ModuleName Recovery.Environment `
            -CommandName Test-RecoveryRegistryPath `
            -MockWith { throw 'Registry should not be queried.' }

        Test-RecoveryWinPE | Should -BeFalse
        Should -Invoke -ModuleName Recovery.Environment `
            -CommandName Test-RecoveryRegistryPath `
            -Times 0
    }

    It 'returns discovery data from its initializer' {
        $environment = Initialize-RecoveryEnvironment

        $environment.DetectedAtUtc | Should -BeOfType ([DateTime])
        $environment.PSObject.Properties.Name |
            Should -Contain 'IsWinPE'
    }
}
