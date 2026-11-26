#Requires -Version 5.1

Describe 'Prime.Configuration' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Core/Configuration/Prime.Configuration.psd1') -Force
    }

    It 'provides safe defaults when persistent configuration is absent' {
        $configuration = Import-PrimePlatformConfiguration `
            -Path (Join-Path $TestDrive 'missing.psd1')

        $configuration.SchemaVersion | Should -Be '1.0'
        $configuration.PlatformData.SelectedIdentity | Should -BeNullOrEmpty
        $configuration.Modules.DriverLoading.Enabled | Should -BeTrue
    }

    It 'rejects an unsupported schema version' {
        $path = Join-Path $TestDrive 'invalid.psd1'
        Set-Content $path -Value "@{ SchemaId = 'evac.platform-config'; SchemaVersion = '2.0' }"

        { Import-PrimePlatformConfiguration -Path $path } |
            Should -Throw '*Unsupported platform configuration schema*'
    }

    It 'rejects credential material in platform configuration' {
        $path = Join-Path $TestDrive 'credential.psd1'
        Set-Content $path -Value "@{ SchemaId = 'evac.platform-config'; SchemaVersion = '1.0'; Credentials = @{} }"

        { Import-PrimePlatformConfiguration -Path $path } |
            Should -Throw '*must not contain credential material*'
    }
}
