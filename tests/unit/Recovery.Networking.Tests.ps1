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
        Mock -ModuleName Recovery.Networking Get-RecoveryNetworkHardwareCandidate {
            [pscustomobject]@{
                InstanceId='PCI\VEN_8086&DEV_1234'
                HardwareIds=@('PCI\VEN_8086&DEV_1234')
            }
        }

        $inventory = Initialize-RecoveryNetworking

        $inventory.CommandStatus | Should -Be 'Succeeded'
        $inventory.CapabilityState | Should -Be 'Unavailable'
        $inventory.CapabilityReason | Should -Be 'NoAdaptersDetected'
        $inventory.Warnings -join ' ' | Should -Match 'no network adapters'
        $inventory.HardwareCandidates[0].InstanceId | Should -Be `
            'PCI\VEN_8086&DEV_1234'
    }

    It 'enumerates likely network PCI hardware including a missing-driver device' {
        Mock -ModuleName Recovery.Networking Invoke-RecoveryNetworkHardwareQuery {
            @(
                [pscustomobject]@{
                    Name='Ethernet Controller'; PNPDeviceID='PCI\VEN_8086&DEV_1234'
                    PNPClass=$null; ConfigManagerErrorCode=28
                    HardwareID=@('PCI\VEN_8086&DEV_1234&SUBSYS_0001')
                    CompatibleID=@('PCI\CC_020000')
                }
                [pscustomobject]@{
                    Name='Audio Device'; PNPDeviceID='PCI\VEN_9999&DEV_0001'
                    PNPClass='Media'; ConfigManagerErrorCode=0
                    CompatibleID=@('PCI\CC_040300')
                }
            )
        }

        $candidates = @(Get-RecoveryNetworkHardwareCandidate)

        $candidates.Count | Should -Be 1
        $candidates[0].InstanceId | Should -Be 'PCI\VEN_8086&DEV_1234'
        $candidates[0].HardwareIds | Should -Contain `
            'PCI\VEN_8086&DEV_1234&SUBSYS_0001'
        $candidates[0].Likelihood | Should -Be 'LikelyNetworkAdapter'
    }

    It 'runs post-drvload rediscovery DHCP validation and trusted-time upgrade' {
        InModuleScope Recovery.Networking {
            $script:inventoryCall = 0
            Mock Get-RecoveryNetworkInventory {
                $script:inventoryCall++
                [pscustomobject]@{
                    IsUsable = $script:inventoryCall -gt 1
                    Adapters = @(); IPConfigurations = @()
                }
            }
            Mock Get-RecoveryNetworkHardwareCandidate {
                [pscustomobject]@{
                    InstanceId='PCI\VEN_8086&DEV_1234'
                    HardwareIds=@('PCI\VEN_8086&DEV_1234')
                }
            }
            Mock Invoke-RecoveryPnpRediscovery {
                [pscustomobject]@{ Attempted=$true; Succeeded=$true }
            }
            Mock Invoke-RecoveryNetworkInitialization {
                [pscustomobject]@{ Attempted=$true; Succeeded=$true }
            }
            Mock Invoke-RecoveryDhcpRenewal {
                [pscustomobject]@{ Attempted=$true; Succeeded=$true }
            }
            Mock Test-RecoveryDnsResolution {
                [pscustomobject]@{ Name=$Name; Succeeded=$true; Addresses=@('192.0.2.1') }
            }
            Mock Test-RecoveryNetworkConnectivity {
                [pscustomobject]@{ Target=$Target; Reachable=$true }
            }
            Mock Initialize-RecoveryTime {
                [pscustomobject]@{
                    TimeSource='NetworkTime'; TimeSourceConfidence='Trusted'
                    TimestampsTrusted=$true
                }
            }

            $result = Invoke-RecoveryNicRecovery `
                -DriverLoadResult ([pscustomobject]@{ Status='Succeeded' }) `
                -ConnectivityTarget '192.0.2.1' -DnsName 'time.example'

            $result.BeforeInventory.IsUsable | Should -BeFalse
            $result.AfterInventory.IsUsable | Should -BeTrue
            $result.PnpRediscovery.Succeeded | Should -BeTrue
            $result.NetworkInitialization.Succeeded | Should -BeTrue
            $result.DhcpRenewal.Succeeded | Should -BeTrue
            $result.DnsTest.Succeeded | Should -BeTrue
            $result.ConnectivityTest.Reachable | Should -BeTrue
            $result.Time.TimeSource | Should -Be 'NetworkTime'
            $result.TimestampConfidenceUpgraded | Should -BeTrue
            Should -Invoke Initialize-RecoveryTime -Times 1 `
                -ParameterFilter { $Force }
        }
    }

    It 'does not start NIC recovery after a failed driver load' {
        InModuleScope Recovery.Networking {
            Mock Invoke-RecoveryPnpRediscovery {}

            { Invoke-RecoveryNicRecovery `
                    -DriverLoadResult ([pscustomobject]@{ Status='Failed' }) `
                    -ConnectivityTarget '192.0.2.1' -DnsName 'time.example' } |
                Should -Throw '*successful explicitly confirmed driver-load*'
            Should -Invoke Invoke-RecoveryPnpRediscovery -Times 0
        }
    }

    It 'keeps wired recovery free of Wi-Fi association' {
        InModuleScope Recovery.Networking {
            Mock Get-RecoveryNetworkInventory {
                [pscustomobject]@{IsUsable=$true;Adapters=@();IPConfigurations=@()}
            }
            Mock Get-RecoveryNetworkHardwareCandidate { @() }
            Mock Invoke-RecoveryPnpRediscovery { [pscustomobject]@{Succeeded=$true} }
            Mock Invoke-RecoveryNetworkInitialization { [pscustomobject]@{Succeeded=$true} }
            Mock Get-RecoveryNetworkAdapter {
                [pscustomobject]@{Name='Ethernet';Description='Intel Ethernet'}
            }
            Mock Invoke-RecoveryWifiAssociation { throw 'must not associate' }
            Mock Invoke-RecoveryDhcpRenewal { [pscustomobject]@{Succeeded=$true} }
            Mock Test-RecoveryDnsResolution { [pscustomobject]@{Succeeded=$false} }
            Mock Test-RecoveryNetworkConnectivity { [pscustomobject]@{Reachable=$false} }

            $result = Invoke-RecoveryNicRecovery `
                -DriverLoadResult ([pscustomobject]@{Status='Succeeded'}) `
                -ConnectivityTarget '192.0.2.1' -DnsName 'time.example'

            $result.WirelessAdapters.Count | Should -Be 0
            $result.WifiAssociation | Should -BeNullOrEmpty
            Should -Invoke Invoke-RecoveryWifiAssociation -Times 0
            Should -Invoke Invoke-RecoveryDhcpRenewal -Times 1
        }
    }

    It 'associates a recovered wireless adapter before DHCP' {
        InModuleScope Recovery.Networking {
            $script:sequence = New-Object System.Collections.Generic.List[string]
            Mock Get-RecoveryNetworkInventory {
                [pscustomobject]@{IsUsable=$true;Adapters=@();IPConfigurations=@()}
            }
            Mock Get-RecoveryNetworkHardwareCandidate { @() }
            Mock Invoke-RecoveryPnpRediscovery { [pscustomobject]@{Succeeded=$true} }
            Mock Invoke-RecoveryNetworkInitialization { [pscustomobject]@{Succeeded=$true} }
            Mock Get-RecoveryNetworkAdapter {
                [pscustomobject]@{Name='Wi-Fi';Description='Intel Wireless AX210'}
            }
            Mock Invoke-RecoveryWifiAssociation {
                $script:sequence.Add('wifi')
                [pscustomobject]@{Succeeded=$true;Ssid=$Ssid}
            }
            Mock Invoke-RecoveryDhcpRenewal {
                $script:sequence.Add('dhcp')
                [pscustomobject]@{Succeeded=$true}
            }
            Mock Test-RecoveryDnsResolution { [pscustomobject]@{Succeeded=$false} }
            Mock Test-RecoveryNetworkConnectivity { [pscustomobject]@{Reachable=$false} }
            $secret = ConvertTo-SecureString 'fixture-only' -AsPlainText -Force

            $result = Invoke-RecoveryNicRecovery `
                -DriverLoadResult ([pscustomobject]@{Status='Succeeded'}) `
                -ConnectivityTarget '192.0.2.1' -DnsName 'time.example' `
                -WifiSsid 'Lab WiFi' -WifiPassphrase $secret

            $result.WifiAssociation.Succeeded | Should -BeTrue
            $script:sequence.ToArray() | Should -Be @('wifi','dhcp')
            ($result | ConvertTo-Json -Depth 8) | Should -Not -Match 'fixture-only'
        }
    }

    It 'rescans and initializes before discovering wireless SSIDs' {
        InModuleScope Recovery.Networking {
            $script:sequence = New-Object System.Collections.Generic.List[string]
            Mock Invoke-RecoveryPnpRediscovery {
                $script:sequence.Add('pnp'); [pscustomobject]@{Succeeded=$true}
            }
            Mock Invoke-RecoveryNetworkInitialization {
                $script:sequence.Add('initialize'); [pscustomobject]@{Succeeded=$true}
            }
            Mock Get-RecoveryNetworkAdapter {
                $script:sequence.Add('adapters')
                [pscustomobject]@{
                    Name='Wi-Fi';InterfaceAlias='Wi-Fi';Description='Wireless AX210'}
            }
            Mock Get-RecoveryWifiNetwork {
                $script:sequence.Add('scan')
                [pscustomobject]@{Available=$true;Networks=@('Lab WiFi');Error=$null}
            }

            $result = Invoke-RecoveryWifiDiscovery

            $result.IsWireless | Should -BeTrue
            $result.Networks | Should -Contain 'Lab WiFi'
            $result.CapabilityReason | Should -Be 'WlanCommandsAvailable'
            $script:sequence.ToArray() | Should -Be `
                @('pnp','initialize','adapters','scan')
        }
    }

    It 'reports an unavailable WLAN stack without attempting association' {
        InModuleScope Recovery.Networking {
            Mock Invoke-RecoveryPnpRediscovery { [pscustomobject]@{Succeeded=$true} }
            Mock Invoke-RecoveryNetworkInitialization { [pscustomobject]@{Succeeded=$true} }
            Mock Get-RecoveryNetworkAdapter {
                [pscustomobject]@{
                    Name='Wi-Fi';InterfaceAlias='Wi-Fi';Description='Wireless AX210'}
            }
            Mock Get-RecoveryWifiNetwork {
                [pscustomobject]@{
                    Available=$false;Networks=@();Error='wlan context unavailable'}
            }

            $result = Invoke-RecoveryWifiDiscovery

            $result.IsWireless | Should -BeTrue
            $result.Available | Should -BeFalse
            $result.CapabilityReason | Should -Be 'WlanCommandsUnavailable'
            $result.Error | Should -Be 'wlan context unavailable'
        }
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
