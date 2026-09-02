#Requires -Version 5.1

Describe 'Recovery.DriverLoading' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path `
            $root `
            'modules/DriverLoading/Recovery.DriverLoading.psm1'
    }

    BeforeEach {
        Remove-Module Recovery.DriverLoading -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
    }

    AfterEach {
        Remove-Module Recovery.DriverLoading -ErrorAction SilentlyContinue
    }

    It 'normalizes installed signed-driver information' {
        Mock -ModuleName Recovery.DriverLoading `
            -CommandName Invoke-RecoveryDriverQuery `
            -MockWith {
                [pscustomobject]@{
                    DeviceName = 'Example Network Adapter'
                    DeviceClass = 'NET'
                    DeviceID = 'PCI\VEN_0000'
                    Manufacturer = 'Example'
                    DriverProviderName = 'Example'
                    DriverVersion = '1.2.3.4'
                    DriverDate = [DateTime]'2026-01-01'
                    InfName = 'oem1.inf'
                    IsSigned = $true
                    Signer = 'Example Signer'
                    Started = $true
                    Status = 'OK'
                }
            }

        $driver = Get-RecoveryDriver

        $driver.DeviceClass | Should -Be 'NET'
        $driver.DriverVersion | Should -Be '1.2.3.4'
        $driver.InfName | Should -Be 'oem1.inf'
        $driver.IsSigned | Should -BeTrue
    }

    It 'returns an empty inventory when no provider is available' {
        Mock -ModuleName Recovery.DriverLoading `
            -CommandName Get-RecoveryDriverProvider `
            -MockWith { $null }
        Mock -ModuleName Recovery.DriverLoading `
            -CommandName Invoke-RecoveryDriverQuery `
            -MockWith { @() }

        $inventory = Initialize-RecoveryDriverLoading

        $inventory.Provider | Should -BeNullOrEmpty
        $inventory.Drivers.Count | Should -Be 0
    }

    It 'contains no driver mutation commands' {
        $tokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile(
            $modulePath,
            [ref]$tokens,
            [ref]$parseErrors
        )
        $commands = $ast.FindAll(
            {
                param($node)
                $node -is [System.Management.Automation.Language.CommandAst]
            },
            $true
        ) | ForEach-Object { $_.GetCommandName() }
        $forbidden = @(
            'Add-WindowsDriver'
            'Remove-WindowsDriver'
            'pnputil.exe'
            'drvload.exe'
        )

        $parseErrors.Count | Should -Be 0
        foreach ($command in $forbidden) {
            $commands | Should -Not -Contain $command
        }
    }
}
