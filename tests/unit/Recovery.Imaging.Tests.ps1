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
}
