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

    It 'normalizes installed DISM driver-package information' {
        Mock -ModuleName Recovery.DriverLoading `
            -CommandName Invoke-RecoveryDriverQuery `
            -MockWith {
                [pscustomobject]@{
                    Driver = 'oem1.inf'
                    OriginalFileName = 'example.inf'
                    ClassName = 'Net'
                    ProviderName = 'Example'
                    Version = '1.2.3.4'
                    Date = [DateTime]'2026-01-01'
                    Inbox = $false
                }
            }

        $driver = Get-RecoveryDriver

        $driver.PublishedName | Should -Be 'oem1.inf'
        $driver.OriginalFileName | Should -Be 'example.inf'
        $driver.ClassName | Should -Be 'Net'
        $driver.Version | Should -Be '1.2.3.4'
        $driver.Source | Should -Be 'InstalledDriverPackage'
    }

    It 'prefers PowerShell DISM and falls back to dism.exe for packages' {
        InModuleScope Recovery.DriverLoading {
            Mock Get-Command {
                if ($Name -eq 'Get-WindowsDriver') { return 'Get-WindowsDriver' }
                if ($Name -eq 'dism.exe') {
                    return [pscustomobject]@{ Source='dism.exe' }
                }
                return $null
            }
            Get-RecoveryDriverProvider | Should -Be 'PowerShellDism'

            Mock Get-Command {
                if ($Name -eq 'dism.exe') {
                    return [pscustomobject]@{ Source='dism.exe' }
                }
                return $null
            }
            Get-RecoveryDriverProvider | Should -Be 'DismExe'
        }
    }

    It 'normalizes detected devices separately from installed packages' {
        Mock -ModuleName Recovery.DriverLoading Invoke-RecoveryDeviceQuery {
            [pscustomobject]@{
                Name='Example Network Adapter'; PNPDeviceID='PCI\VEN_0000'
                PNPClass='Net'; Status='Error'; ConfigManagerErrorCode=28
            }
        }

        $device = Get-RecoveryDetectedDevice

        $device.InstanceId | Should -Be 'PCI\VEN_0000'
        $device.Class | Should -Be 'Net'
        $device.ProblemCode | Should -Be 28
        $device.Source | Should -Be 'DetectedOrLoadedDevice'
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
        Mock -ModuleName Recovery.DriverLoading Get-RecoveryDeviceProvider {
            $null
        }

        $inventory = Initialize-RecoveryDriverLoading

        $inventory.Provider | Should -BeNullOrEmpty
        $inventory.Drivers.Count | Should -Be 0
        $inventory.CommandStatus | Should -Be 'Succeeded'
        $inventory.CapabilityState | Should -Be 'Unavailable'
        $inventory.CapabilityReason | Should -Be 'InventoryProviderUnavailable'
        $inventory.DriverLoadCapabilityState | Should -Be 'Unavailable'
        $inventory.InstalledDriverPackages.Count | Should -Be 0
        $inventory.DetectedDevices.Count | Should -Be 0
    }

    It 'keeps driver loading available when package inventory is unavailable' {
        Mock -ModuleName Recovery.DriverLoading Get-RecoveryDriverProvider {
            $null
        }
        Mock -ModuleName Recovery.DriverLoading Get-RecoveryDeviceProvider {
            'CIM'
        }
        Mock -ModuleName Recovery.DriverLoading Get-RecoveryDetectedDevice {
            @()
        }
        Mock -ModuleName Recovery.DriverLoading Get-RecoveryDriver {
            throw 'must not query packages'
        }
        Mock -ModuleName Recovery.DriverLoading Get-RecoveryDriverLoader {
            [pscustomobject]@{ Source = 'X:\Windows\System32\drvload.exe' }
        }

        $inventory = Initialize-RecoveryDriverLoading

        $inventory.CommandStatus | Should -Be 'Succeeded'
        $inventory.CapabilityState | Should -Be 'Unavailable'
        $inventory.CapabilityReason | Should -Be 'InventoryProviderUnavailable'
        $inventory.DriverLoadCapabilityState | Should -Be 'Available'
        $inventory.Drivers.Count | Should -Be 0
        $inventory.InventoryError | Should -BeNullOrEmpty
        $inventory.DetectedDeviceCapabilityState | Should -Be 'Available'
    }

    It 'does not use Win32_PnPSignedDriver as an inventory authority' {
        (Get-Content -LiteralPath $modulePath -Raw) |
            Should -Not -Match 'Win32_PnPSignedDriver'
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

        $plan = New-RecoveryDriverLoadPlan -Path $directory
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

    It 'allows low-risk runtime driver loading without a technician confirmation challenge' {
        $directory = Join-Path $TestDrive 'direct-driver'
        [void](New-Item -Path $directory -ItemType Directory -Force)
        Set-Content -LiteralPath (Join-Path $directory 'nic.inf') -Value 'nic'
        Mock -ModuleName Recovery.DriverLoading Get-RecoveryDriverLoader {
            [pscustomobject]@{ Source = 'drvload.exe' }
        }
        Mock -ModuleName Recovery.DriverLoading Invoke-RecoveryNativeDriverLoad {
            [pscustomobject]@{ ExitCode = 0; Output = @('loaded') }
        }

        $plan = New-RecoveryDriverLoadPlan -Path $directory
        $result = Invoke-RecoveryDriverLoad -Plan $plan

        $result.Status | Should -Be 'Succeeded'
        $result.SucceededCount | Should -Be 1
        Should -Invoke -ModuleName Recovery.DriverLoading `
            Invoke-RecoveryNativeDriverLoad -Times 1
    }

    It 'plans one explicit INF and reports hardware-ID matches without inferring authority' {
        $directory = Join-Path $TestDrive 'matched-driver'
        [void](New-Item -Path $directory -ItemType Directory -Force)
        $matchingInf = Join-Path $directory 'nic.inf'
        $otherInf = Join-Path $directory 'other.inf'
        Set-Content -LiteralPath $matchingInf -Value `
            'PCI\VEN_8086&DEV_1234 = InstallSection'
        Set-Content -LiteralPath $otherInf -Value 'PCI\VEN_9999&DEV_9999'
        Mock -ModuleName Recovery.DriverLoading Get-RecoveryDriverLoader {
            [pscustomobject]@{ Source = 'drvload.exe' }
        }

        $plan = New-RecoveryDriverLoadPlan -Path $matchingInf `
            -HardwareId 'PCI\VEN_8086&DEV_1234'

        $plan.Parameters.SelectionType | Should -Be 'InfFile'
        @($plan.Parameters.InfFiles).Count | Should -Be 1
        $plan.Parameters.HardwareMatchState | Should -Be 'Matched'
        $plan.Parameters.InfFiles[0].MatchedHardwareIds | Should -Contain `
            'PCI\VEN_8086&DEV_1234'
        $plan.PlannedMutations[0].Target | Should -Be $matchingInf
    }

    It 'warns but does not silently reject an explicitly selected unmatched INF' {
        $directory = Join-Path $TestDrive 'unmatched-driver'
        [void](New-Item -Path $directory -ItemType Directory -Force)
        Set-Content -LiteralPath (Join-Path $directory 'nic.inf') `
            -Value 'PCI\VEN_9999&DEV_9999'
        Mock -ModuleName Recovery.DriverLoading Get-RecoveryDriverLoader {
            [pscustomobject]@{ Source = 'drvload.exe' }
        }

        $plan = New-RecoveryDriverLoadPlan -Path $directory `
            -HardwareId 'PCI\VEN_8086&DEV_1234'

        $plan.Parameters.HardwareMatchState | Should -Be 'NoMatch'
        $plan.Warnings -join ' ' | Should -Match 'No selected INF text matched'
    }

    It 'exports offline DriverStore discovery through the packaged module manifest' {
        Remove-Module Recovery.DriverLoading -ErrorAction SilentlyContinue
        Import-Module (Join-Path $root 'src/Drivers/Recovery.DriverLoading.psd1') -Force
        Get-Command Find-RecoveryOfflineNetworkDriver -Module Recovery.DriverLoading |
            Should -Not -BeNullOrEmpty
    }

    It 'finds a generic offline Driver Store NIC INF for a more-specific device ID' {
        $windows = Join-Path $TestDrive 'offline-prefix\Windows'
        $folder = Join-Path $windows 'System32\DriverStore\FileRepository\netwtw6e'
        [void](New-Item -Path $folder -ItemType Directory -Force)
        Set-Content -LiteralPath (Join-Path $folder 'netwtw6e.inf') -Value @'
[Version]
Class=Net
Provider=%Intel%
DriverVer=03/06/2026,23.1.0.0
[Models]
%AX210%=Install, PCI\VEN_8086&DEV_2725
'@
        $result = Find-RecoveryOfflineNetworkDriver `
            -WindowsInstallation ([pscustomobject]@{
                WindowsPath=$windows; IsAccessible=$true }) `
            -HardwareCandidate ([pscustomobject]@{
                HardwareIds=@('PCI\VEN_8086&DEV_2725&SUBSYS_00248086&REV_1A')
                CompatibleIds=@('PCI\VEN_8086&DEV_2725') })

        $result.MatchCount | Should -Be 1
        $result.Recommended.MatchKind | Should -Be 'ExactCompatibleId'
        $result.Recommended.MatchedInfId | Should -Be 'PCI\VEN_8086&DEV_2725'
        $result.WindowsInstallations[0].InfCount | Should -Be 1
    }

    It 'ranks an exact offline Driver Store match ahead of a compatible match' {
        $windows = Join-Path $TestDrive 'offline-ranked\Windows'
        $store = Join-Path $windows 'System32\DriverStore\FileRepository'
        [void](New-Item -Path (Join-Path $store 'exact') -ItemType Directory -Force)
        [void](New-Item -Path (Join-Path $store 'compatible') -ItemType Directory -Force)
        Set-Content -LiteralPath (Join-Path $store 'exact\exact.inf') -Value "[Version]`nClass=Net`n[Models]`n%NIC%=Install, PCI\VEN_8086&DEV_2725&SUBSYS_00248086"
        Set-Content -LiteralPath (Join-Path $store 'compatible\compatible.inf') -Value "[Version]`nClass=Net`n[Models]`n%NIC%=Install, PCI\VEN_8086&DEV_2725"
        $result = Find-RecoveryOfflineNetworkDriver `
            -WindowsInstallation ([pscustomobject]@{WindowsPath=$windows;IsAccessible=$true}) `
            -HardwareCandidate ([pscustomobject]@{
                HardwareIds=@('PCI\VEN_8086&DEV_2725&SUBSYS_00248086')
                CompatibleIds=@('PCI\VEN_8086&DEV_2725')})

        $result.MatchCount | Should -Be 2
        $result.Matches[0].MatchKind | Should -Be 'ExactHardwareId'
        $result.Matches[1].MatchKind | Should -Be 'ExactCompatibleId'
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
        $plan = New-RecoveryDriverLoadPlan -Path $directory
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
