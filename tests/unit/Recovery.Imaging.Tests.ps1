#Requires -Version 5.1

Describe 'Recovery.Imaging engine' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Core/Operations/Recovery.Core.psd1') -Force
        Import-Module (Join-Path $root 'src/Imaging/Engine/Recovery.Imaging.psd1') -Force
    }

    BeforeEach {
        $script:capability = New-RecoveryCapability -Name InspectWim
    }

    It 'selects an available provider by capability' {
        $provider = New-RecoveryProviderDescriptor `
            -ProviderId test.available -Name Test -Version 1 `
            -Capabilities @($capability) `
            -Constraints @{ Available = $true } `
            -Handlers @{ InspectWim = { 'ok' } }

        (Select-RecoveryImagingProvider `
                -Capability InspectWim `
                -Providers @($provider)).ProviderId | Should -Be 'test.available'
    }

    It 'falls back after a read-only provider failure' {
        $first = New-RecoveryProviderDescriptor `
            -ProviderId test.first -Name First -Version 1 `
            -Capabilities @($capability) `
            -Constraints @{ Available = $true } `
            -Handlers @{ InspectWim = { throw 'first failed' } }
        $second = New-RecoveryProviderDescriptor `
            -ProviderId test.second -Name Second -Version 1 `
            -Capabilities @($capability) `
            -Constraints @{ Available = $true } `
            -Handlers @{ InspectWim = { [pscustomobject]@{ Images = @() } } }

        $result = Invoke-RecoveryImagingOperation `
            -OperationType InspectWim `
            -Parameters @{ ImagePath = 'test.wim' } `
            -Providers @($first, $second)

        $result.Status | Should -Be 'Succeeded'
        $result.ProviderId | Should -Be 'test.second'
    }

    It 'normalizes failures from a fixed provider' {
        $provider = New-RecoveryProviderDescriptor `
            -ProviderId test.fixed -Name Fixed -Version 1 `
            -Capabilities @($capability) `
            -Constraints @{ Available = $true } `
            -Handlers @{ InspectWim = { throw 'native detail' } }

        $result = Invoke-RecoveryImagingOperation `
            -OperationType InspectWim `
            -Parameters @{ ImagePath = 'test.wim' } `
            -Providers @($provider) `
            -ProviderId test.fixed

        $result.Status | Should -Be 'Failed'
        $result.Errors[0].Code | Should -Be 'Imaging.ProviderFailure'
        $result.Errors[0].ProviderId | Should -Be 'test.fixed'
    }

    It 'never accepts an unbound mutating operation' {
        {
            Invoke-RecoveryImagingOperation `
                -OperationType Apply `
                -Parameters @{} `
                -Providers @() `
                -IsMutating $true
        } | Should -Throw '*require a provider fixed by the plan*'
    }

    It 'queries each DISM image index for complete metadata' {
        InModuleScope Recovery.Imaging.Dism {
            Mock Get-WindowsImage {
                if ([int]$Index -eq 1) {
                    return [pscustomobject]@{
                        ImageIndex = $Index
                        ImageName = 'Microsoft Windows PE (amd64)'
                        ImageDescription = 'Detailed image'
                        ImageSize = [UInt64]4096
                        Architecture = [UInt32]9
                        Version = '10.0.26100.1'
                        EditionId = 'WindowsPE'
                        InstallationType = 'WindowsPE'
                        Languages = @('en-US')
                        CreatedTime = [DateTime]'2026-01-01'
                        ModifiedTime = [DateTime]'2026-01-02'
                        WIMBoot = $false
                    }
                }
                return [pscustomobject]@{
                    ImageIndex = [UInt32]1
                    ImageName = 'Microsoft Windows PE (amd64)'
                    ImageDescription = 'Summary image'
                    ImageSize = [UInt64]4096
                }
            }

            $result = Invoke-RecoveryDismWimInspection -ImagePath 'test.wim'

            $result.Images.Count | Should -Be 1
            $result.Images[0].Architecture | Should -Be 9
            $result.Images[0].Version | Should -Be '10.0.26100.1'
            $result.Images[0].Languages | Should -Contain 'en-US'
            Should -Invoke Get-WindowsImage `
                -ParameterFilter { $ImagePath -eq 'test.wim' -and $Index -eq 1 } `
                -Times 1
        }
    }
}
