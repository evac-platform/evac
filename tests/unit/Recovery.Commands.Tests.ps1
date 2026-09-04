#Requires -Version 5.1

Describe 'Recovery.Commands' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Commands/Recovery.Commands.psd1') -Force
        function New-TestPlatformContext {
            return [pscustomobject][ordered]@{
                ContextVersion = '1.0'; SessionId = [Guid]::NewGuid()
                Environment = [pscustomobject]@{ IsWinPE = $true }
                Storage = [pscustomobject]@{ Disks = @([pscustomobject]@{ StableId = 'disk-id' }) }
                Networking = [pscustomobject]@{ Adapters = @([pscustomobject]@{ Name = 'Ethernet' }) }
                Diagnostics = $null
                Providers = @([pscustomobject]@{ ProviderId = 'microsoft.dism'; Name = 'Microsoft DISM'; Version = '1.0'; Capabilities = @([pscustomobject]@{ Name = 'InspectWim'; IsMutating = $false }); Constraints = [pscustomobject]@{ Available = $true }; Handlers = @{ InspectWim = { throw 'not exposed' } } })
                Modules = [pscustomobject]@{ Environment = [pscustomobject]@{}; Storage = [pscustomobject]@{}; Networking = [pscustomobject]@{}; DriverLoading = $null; Diagnostics = $null }
            }
        }
    }

    It 'publishes only read-only framework-neutral commands' {
        $catalog = @(Get-RecoveryCommandCatalog)
        $catalog.Count | Should -Be 6
        @($catalog | Where-Object IsMutating).Count | Should -Be 0
        $catalog.Name | Should -Contain 'platform.status'
        $catalog.Name | Should -Contain 'platform.preflight'
        @($catalog | Where-Object Phase -eq 'Validation').Count | Should -Be 1
    }

    It 'returns normalized status from explicit context' {
        $context = New-TestPlatformContext
        $result = Invoke-RecoveryCommand -Name 'platform.status' -Context $context
        $result.Status | Should -Be 'Succeeded'
        $result.Data.SessionId | Should -Be ([string]$context.SessionId)
        $result.Data.Modules.Storage | Should -BeTrue
        $result.Data.Modules.Diagnostics | Should -BeFalse
    }

    It 'returns detached cached inventory' {
        $context = New-TestPlatformContext
        $result = Invoke-RecoveryCommand -Name 'storage.inventory' -Context $context
        $result.Data.Disks[0].StableId = 'changed-copy'
        $context.Storage.Disks[0].StableId | Should -Be 'disk-id'
    }

    It 'does not expose provider handlers' {
        $result = Invoke-RecoveryCommand -Name 'imaging.providers' -Context (New-TestPlatformContext)
        $result.Data[0].ProviderId | Should -Be 'microsoft.dism'
        $result.Data[0].PSObject.Properties.Name | Should -Not -Contain 'Handlers'
    }

    It 'rejects unknown commands and invalid contexts' {
        { Invoke-RecoveryCommand -Name unknown -Context (New-TestPlatformContext) } | Should -Throw '*Unknown recovery command*'
        { Invoke-RecoveryCommand -Name platform.status -Context ([pscustomobject]@{}) } | Should -Throw '*supported PlatformContext*'
    }

    It 'returns a successful runtime preflight from cached context' {
        $context = New-TestPlatformContext
        $context.Environment | Add-Member `
            -NotePropertyName PowerShellVersion `
            -NotePropertyValue '5.1.26100.1'
        $result = Invoke-RecoveryCommand `
            -Name 'platform.preflight' `
            -Context $context

        $result.Status | Should -Be 'Succeeded'
        $result.Data.SchemaId | Should -Be 'winpe-recovery.preflight-report'
        $result.Data.Passed | Should -BeTrue
        $result.Errors.Count | Should -Be 0
    }

    It 'normalizes failed preflight checks as operation errors' {
        $context = New-TestPlatformContext
        $context.Environment.IsWinPE = $false
        $context.Environment | Add-Member `
            -NotePropertyName PowerShellVersion `
            -NotePropertyValue '4.0'
        $context.Storage = $null
        $context.Providers = @()
        $result = Invoke-RecoveryCommand `
            -Name 'platform.preflight' `
            -Context $context

        $result.Status | Should -Be 'Failed'
        $result.Data.Passed | Should -BeFalse
        $result.Errors.Count | Should -Be 4
        $result.Errors.Code | Should -Contain 'Preflight.StorageInventory'
    }

    It 'rejects undeclared command parameters' {
        {
            Invoke-RecoveryCommand `
                -Name platform.status `
                -Context (New-TestPlatformContext) `
                -Parameters @{ Unexpected = $true }
        } | Should -Throw '*does not accept parameters*'
    }

    It 'contains no host discovery or mutation commands' {
        $source = Get-Content (Join-Path $root 'src/Commands/Recovery.Commands.psm1') -Raw
        foreach ($command in @('Get-Disk','Get-Partition','Get-Volume','Get-WindowsImage','Mount-WindowsImage','Add-WindowsPackage','Clear-Disk','Format-Volume','New-Partition','net use')) {
            $source | Should -Not -Match ([regex]::Escape($command))
        }
    }
}
