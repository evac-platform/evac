#Requires -Version 5.1

Describe 'Recovery.DriverLoading' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path `
            $root `
            'src/Drivers/Recovery.DriverLoading.psm1'
        $confirmationModulePath = Join-Path $root `
            'src/Core/Confirmation/Recovery.Confirmation.psd1'
    }

    BeforeEach {
        Remove-Module Recovery.DriverLoading -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
        Import-Module $confirmationModulePath -Force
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
        Mock -ModuleName Recovery.DriverLoading `
            -CommandName Get-RecoveryDriverLoader `
            -MockWith { $null }

        $inventory = Initialize-RecoveryDriverLoading

        $inventory.Provider | Should -BeNullOrEmpty
        $inventory.Drivers.Count | Should -Be 0
        $inventory.CommandStatus | Should -Be 'Succeeded'
        $inventory.CapabilityState | Should -Be 'Unavailable'
        $inventory.CapabilityReason | Should -Be 'InventoryProviderUnavailable'
        $inventory.DriverLoadCapabilityState | Should -Be 'Unavailable'
    }

    It 'keeps driver loading available when WinPE lacks the signed-driver CIM class' {
        Mock -ModuleName Recovery.DriverLoading Get-RecoveryDriverProvider { 'CIM' }
        Mock -ModuleName Recovery.DriverLoading Get-RecoveryDriver {
            throw 'Invalid class'
        }
        Mock -ModuleName Recovery.DriverLoading Get-RecoveryDriverLoader {
            [pscustomobject]@{ Source = 'X:\Windows\System32\drvload.exe' }
        }

        $inventory = Initialize-RecoveryDriverLoading

        $inventory.CommandStatus | Should -Be 'Succeeded'
        $inventory.CapabilityState | Should -Be 'Unavailable'
        $inventory.CapabilityReason | Should -Be 'SignedDriverInventoryClassUnavailable'
        $inventory.DriverLoadCapabilityState | Should -Be 'Available'
        $inventory.Drivers.Count | Should -Be 0
        $inventory.InventoryError.Message | Should -Match 'Invalid class'
    }

    It 'loads only the exact confirmed top-level INF set' {
        $directory = Join-Path $TestDrive 'drivers'
        [void](New-Item -Path (Join-Path $directory 'nested') `
            -ItemType Directory -Force)
        Set-Content -LiteralPath (Join-Path $directory 'nic.inf') -Value 'nic'
        Set-Content -LiteralPath (Join-Path $directory 'storage.inf') -Value 'storage'
        Set-Content -LiteralPath (Join-Path $directory 'nested\ignored.inf') -Value 'ignored'
        Mock -ModuleName Recovery.DriverLoading Get-RecoveryDriverLoader {
            [pscustomobject]@{ Source = 'drvload.exe' }
        }
        Mock -ModuleName Recovery.DriverLoading Invoke-RecoveryNativeDriverLoad {
            [pscustomobject]@{ ExitCode = 0; Output = @('loaded') }
        }

        $plan = New-RecoveryDriverLoadPlan -DirectoryPath $directory
        $challenge = New-RecoveryOperationConfirmationChallenge `
            -OperationPlan $plan
        $result = Invoke-RecoveryDriverLoad `
            -Plan $plan `
            -Challenge $challenge `
            -ConfirmedPlanId $plan.OperationId `
            -ConfirmationText $challenge.RequiredPhrase

        $plan.Parameters.Recursive | Should -BeFalse
        @($plan.Parameters.InfFiles).Count | Should -Be 2
        $result.Status | Should -Be 'Succeeded'
        $result.SucceededCount | Should -Be 2
        Should -Invoke -ModuleName Recovery.DriverLoading `
            Invoke-RecoveryNativeDriverLoad -Times 2
    }

    It 'fails closed when INF content changes after confirmation' {
        $directory = Join-Path $TestDrive 'changed-drivers'
        [void](New-Item -Path $directory -ItemType Directory -Force)
        $infPath = Join-Path $directory 'nic.inf'
        Set-Content -LiteralPath $infPath -Value 'before'
        Mock -ModuleName Recovery.DriverLoading Get-RecoveryDriverLoader {
            [pscustomobject]@{ Source = 'drvload.exe' }
        }
        Mock -ModuleName Recovery.DriverLoading Invoke-RecoveryNativeDriverLoad {
            throw 'must not execute'
        }
        $plan = New-RecoveryDriverLoadPlan -DirectoryPath $directory
        $challenge = New-RecoveryOperationConfirmationChallenge `
            -OperationPlan $plan
        Set-Content -LiteralPath $infPath -Value 'after'

        {
            Invoke-RecoveryDriverLoad -Plan $plan -Challenge $challenge `
                -ConfirmedPlanId $plan.OperationId `
                -ConfirmationText $challenge.RequiredPhrase
        } | Should -Throw '*changed after confirmation*'
        Should -Invoke -ModuleName Recovery.DriverLoading `
            Invoke-RecoveryNativeDriverLoad -Times 0
    }
}
