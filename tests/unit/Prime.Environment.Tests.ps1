#Requires -Version 5.1

Describe 'Prime.Environment' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path `
            $root `
            'src/Environment/Prime.Environment.psm1'
    }

    BeforeEach {
        Remove-Module Prime.Environment -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
    }

    AfterEach {
        Remove-Module Prime.Environment -ErrorAction SilentlyContinue
    }

    It 'returns a normalized environment record' {
        $environment = Get-PrimeEnvironment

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
        Mock -ModuleName Prime.Environment `
            -CommandName Test-PrimeWindowsPlatform `
            -MockWith { $true }
        Mock -ModuleName Prime.Environment `
            -CommandName Test-PrimeRegistryPath `
            -ParameterFilter {
                $LiteralPath -eq `
                    'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT'
            } `
            -MockWith { $true }

        Test-PrimeWinPE | Should -BeTrue
    }

    It 'does not probe the registry on non-Windows hosts' {
        Mock -ModuleName Prime.Environment `
            -CommandName Test-PrimeWindowsPlatform `
            -MockWith { $false }
        Mock -ModuleName Prime.Environment `
            -CommandName Test-PrimeRegistryPath `
            -MockWith { throw 'Registry should not be queried.' }

        Test-PrimeWinPE | Should -BeFalse
        Should -Invoke -ModuleName Prime.Environment `
            -CommandName Test-PrimeRegistryPath `
            -Times 0
    }

    It 'returns discovery data from its initializer' {
        $environment = Initialize-PrimeEnvironment

        $environment.DetectedAtUtc | Should -BeOfType ([DateTime])
        $environment.PSObject.Properties.Name |
            Should -Contain 'IsWinPE'
    }

    It 'derives canonical Windows identity and labels the legacy compatibility value' {
        Mock -ModuleName Prime.Environment Test-PrimeWindowsPlatform { $true }
        Mock -ModuleName Prime.Environment Test-PrimeWinPE { $true }
        Mock -ModuleName Prime.Environment Get-ItemProperty {
            [pscustomobject]@{
                ProductName='Microsoft Windows PE'; DisplayVersion='24H2'
                CurrentVersion='6.3'; CurrentMajorVersionNumber=10
                CurrentMinorVersionNumber=0; CurrentBuildNumber='26100'; UBR=1
            }
        }

        $environment = Get-PrimeEnvironment

        $environment.WindowsVersion | Should -Be '10.0.26100.1'
        $environment.WindowsBuild | Should -Be '26100.1'
        $environment.WindowsVersionSource | Should -Be 'RegistryBuildLab'
        $environment.WindowsCompatibilityVersion | Should -Be '6.3'
        $environment.WindowsVersion | Should -Not -Be '6.3'
    }
}
