#Requires -Version 5.1

Describe 'Recovery.Networking' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path `
            $root `
            'src/Networking/Recovery.Networking.psm1'
    }

    BeforeEach {
        Remove-Module Recovery.Networking -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
    }

    AfterEach {
        Remove-Module Recovery.Networking -ErrorAction SilentlyContinue
    }

    It 'normalizes adapter and driver information' {
        Mock -ModuleName Recovery.Networking `
            -CommandName Invoke-RecoveryNetworkAdapterQuery `
            -MockWith {
                [pscustomobject]@{
                    Name                 = 'Ethernet'
                    InterfaceDescription = 'Example Adapter'
                    ifIndex              = 12
                    MacAddress           = '00-11-22-33-44-55'
                    Status               = 'Up'
                    LinkSpeed            = 1000000000
                    DriverVersion         = '1.2.3'
                    DriverProvider        = 'Example Vendor'
                    PnPDeviceID           = 'PCI\VEN_0000'
                    HardwareInterface     = $true
                    Virtual               = $false
                }
            }

        $adapter = Get-RecoveryNetworkAdapter

        $adapter.InterfaceAlias | Should -Be 'Ethernet'
        $adapter.InterfaceIndex | Should -Be 12
        $adapter.Status | Should -Be 'Up'
        $adapter.DriverPresent | Should -BeTrue
        $adapter.DriverVersion | Should -Be '1.2.3'
    }

    It 'normalizes NetTCPIP addresses, gateways, DNS, and DHCP' {
        Mock -ModuleName Recovery.Networking `
            -CommandName Invoke-RecoveryIPConfigurationQuery `
            -MockWith {
                [pscustomobject]@{
                    InterfaceAlias = 'Ethernet'
                    InterfaceIndex = 12
                    IPv4Address = @(
                        [pscustomobject]@{ IPAddress = '192.0.2.10' }
                    )
                    IPv6Address = @(
                        [pscustomobject]@{ IPAddress = '2001:db8::10' }
                    )
                    IPv4DefaultGateway = @(
                        [pscustomobject]@{ NextHop = '192.0.2.1' }
                    )
                    DNSServer = [pscustomobject]@{
                        ServerAddresses = @('192.0.2.53', '2001:db8::53')
                    }
                    NetIPv4Interface = [pscustomobject]@{
                        Dhcp = 'Enabled'
                    }
                }
            }

        $configuration = Get-RecoveryIPConfiguration

        $configuration.IPv4Addresses | Should -Contain '192.0.2.10'
        $configuration.IPv6Addresses | Should -Contain '2001:db8::10'
        $configuration.IPv4Gateways | Should -Contain '192.0.2.1'
        $configuration.DnsServers | Should -Contain '192.0.2.53'
        $configuration.DhcpEnabled | Should -BeTrue
    }

    It 'separates mixed CIM IP addresses by address family' {
        Mock -ModuleName Recovery.Networking `
            -CommandName Invoke-RecoveryIPConfigurationQuery `
            -MockWith {
                [pscustomobject]@{
                    Description = 'CIM Adapter'
                    Index = 3
                    IPAddress = @('198.51.100.10', '2001:db8::20')
                    DefaultIPGateway = @('198.51.100.1', '2001:db8::1')
                    DNSServerSearchOrder = @('198.51.100.53')
                    DHCPEnabled = $false
                }
            }

        $configuration = Get-RecoveryIPConfiguration

        $configuration.IPv4Addresses | Should -Contain '198.51.100.10'
        $configuration.IPv4Addresses | Should -Not -Contain '2001:db8::20'
        $configuration.IPv6Addresses | Should -Contain '2001:db8::20'
        $configuration.IPv4Gateways | Should -Contain '198.51.100.1'
        $configuration.IPv6Gateways | Should -Contain '2001:db8::1'
        $configuration.DhcpEnabled | Should -BeFalse
    }

    It 'tests only the explicitly supplied connectivity target' {
        Mock -ModuleName Recovery.Networking `
            -CommandName Invoke-RecoveryConnectivityTest `
            -ParameterFilter {
                $Target -eq 'gateway.example' -and $Count -eq 2
            } `
            -MockWith { $true }

        $result = Test-RecoveryNetworkConnectivity `
            -Target 'gateway.example' `
            -Count 2

        $result.Target | Should -Be 'gateway.example'
        $result.Reachable | Should -BeTrue
        $result.Error | Should -BeNullOrEmpty
        Should -Invoke -ModuleName Recovery.Networking `
            -CommandName Invoke-RecoveryConnectivityTest `
            -Times 1 `
            -Exactly
    }

    It 'returns an unreachable result when a connectivity probe fails' {
        Mock -ModuleName Recovery.Networking `
            -CommandName Invoke-RecoveryConnectivityTest `
            -MockWith { throw 'No route.' }

        $result = Test-RecoveryNetworkConnectivity -Target 'unreachable.example'

        $result.Reachable | Should -BeFalse
        $result.Error | Should -Be 'No route.'
    }

    It 'returns empty inventories when no Windows providers are available' {
        Mock -ModuleName Recovery.Networking `
            -CommandName Test-RecoveryNetworkCommand `
            -MockWith { $false }
        Mock -ModuleName Recovery.Networking `
            -CommandName Invoke-RecoveryNetworkAdapterQuery `
            -MockWith { @() }
        Mock -ModuleName Recovery.Networking `
            -CommandName Invoke-RecoveryIPConfigurationQuery `
            -MockWith { @() }

        $inventory = Initialize-RecoveryNetworking

        $inventory.AdapterProvider | Should -BeNullOrEmpty
        $inventory.IPProvider | Should -BeNullOrEmpty
        $inventory.Adapters.Count | Should -Be 0
        $inventory.IPConfigurations.Count | Should -Be 0
        $inventory.CommandStatus | Should -Be 'Succeeded'
        $inventory.CapabilityState | Should -Be 'Unavailable'
        $inventory.CapabilityReason | Should -Be 'InventoryProvidersUnavailable'
        $inventory.IsUsable | Should -BeFalse
    }

    It 'distinguishes successful inventory from no adapters detected' {
        Mock -ModuleName Recovery.Networking Test-RecoveryNetworkCommand { $true }
        Mock -ModuleName Recovery.Networking Invoke-RecoveryNetworkAdapterQuery { @() }
        Mock -ModuleName Recovery.Networking Invoke-RecoveryIPConfigurationQuery { @() }

        $inventory = Initialize-RecoveryNetworking

        $inventory.CommandStatus | Should -Be 'Succeeded'
        $inventory.CapabilityState | Should -Be 'Unavailable'
        $inventory.CapabilityReason | Should -Be 'NoAdaptersDetected'
        $inventory.Warnings -join ' ' | Should -Match 'no network adapters'
    }

    It 'contains no network mutation commands' {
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
            'Disable-NetAdapter'
            'Enable-NetAdapter'
            'New-NetIPAddress'
            'Remove-NetIPAddress'
            'Restart-NetAdapter'
            'Set-DnsClientServerAddress'
            'Set-NetIPInterface'
        )

        $parseErrors.Count | Should -Be 0
        foreach ($command in $forbidden) {
            $commands | Should -Not -Contain $command
        }
    }
}
