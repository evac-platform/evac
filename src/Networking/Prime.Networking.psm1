#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$timeModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Core/Time/Prime.Time.psd1'
Import-Module $timeModule -ErrorAction Stop


function Get-PrimeNetworkProperty {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$InputObject,

        [Parameter(Mandatory)]
        [string]$Name
    )

    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) {
        return $null
    }

    return $property.Value
}


function Get-PrimeFirstNetworkProperty {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$InputObject,

        [Parameter(Mandatory)]
        [string[]]$Name
    )

    foreach ($propertyName in $Name) {
        $value = Get-PrimeNetworkProperty `
            -InputObject $InputObject `
            -Name $propertyName
        if ($null -ne $value -and
                -not [string]::IsNullOrWhiteSpace([string]$value)) {
            return $value
        }
    }

    return $null
}


function ConvertTo-PrimeNetworkValueArray {
    [CmdletBinding()]
    param (
        [AllowNull()]
        [object]$Value,

        [string[]]$PropertyName = @()
    )

    $result = New-Object System.Collections.Generic.List[string]
    foreach ($item in @($Value)) {
        if ($null -eq $item) {
            continue
        }

        if ($item -is [string]) {
            if (-not [string]::IsNullOrWhiteSpace($item)) {
                $result.Add($item)
            }
            continue
        }

        $resolved = $null
        foreach ($name in $PropertyName) {
            $resolved = Get-PrimeNetworkProperty `
                -InputObject $item `
                -Name $name
            if ($null -ne $resolved) {
                break
            }
        }

        if ($null -eq $resolved) {
            $resolved = [string]$item
        }

        foreach ($entry in @($resolved)) {
            if (-not [string]::IsNullOrWhiteSpace([string]$entry)) {
                $result.Add([string]$entry)
            }
        }
    }

    return $result.ToArray()
}


function Test-PrimeNetworkCommand {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Name
    )

    return $null -ne (Get-Command -Name $Name -ErrorAction SilentlyContinue)
}


function Invoke-PrimeNetworkAdapterQuery {
    [CmdletBinding()]
    param()

    $netAdapter = Get-Command -Name 'Get-NetAdapter' -ErrorAction SilentlyContinue
    if ($netAdapter) {
        & $netAdapter -ErrorAction Stop
        return
    }

    $getCimInstance = Get-Command `
        -Name 'Get-CimInstance' `
        -ErrorAction SilentlyContinue
    if ($getCimInstance) {
        & $getCimInstance `
            -ClassName 'Win32_NetworkAdapter' `
            -ErrorAction Stop |
            Where-Object {
                $_.PhysicalAdapter -or $_.NetConnectionID
            }
    }
}


function Invoke-PrimeIPConfigurationQuery {
    [CmdletBinding()]
    param()

    $getNetIPConfiguration = Get-Command `
        -Name 'Get-NetIPConfiguration' `
        -ErrorAction SilentlyContinue
    if ($getNetIPConfiguration) {
        if ($getNetIPConfiguration.Parameters.ContainsKey('All')) {
            & $getNetIPConfiguration -All -ErrorAction Stop
        }
        else {
            & $getNetIPConfiguration -ErrorAction Stop
        }
        return
    }

    $getCimInstance = Get-Command `
        -Name 'Get-CimInstance' `
        -ErrorAction SilentlyContinue
    if ($getCimInstance) {
        & $getCimInstance `
            -ClassName 'Win32_NetworkAdapterConfiguration' `
            -Filter 'IPEnabled = TRUE' `
            -ErrorAction Stop
    }
}


function Invoke-PrimeConnectivityTest {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Target,

        [Parameter(Mandatory)]
        [int]$Count,

        [ValidateRange(100, 10000)]
        [int]$TimeoutMilliseconds = 750
    )

    $ping = New-Object System.Net.NetworkInformation.Ping
    try {
        for ($attempt = 0; $attempt -lt $Count; $attempt++) {
            $reply = $ping.Send($Target, $TimeoutMilliseconds)
            if ($reply.Status -eq [Net.NetworkInformation.IPStatus]::Success) {
                return $true
            }
        }
        return $false
    }
    finally { $ping.Dispose() }
}


function Get-PrimeNetworkAdapter {
    <#
    .SYNOPSIS
    Returns a normalized, read-only network-adapter inventory.

    .DESCRIPTION
    Uses NetAdapter cmdlets when present and CIM as a fallback. The function
    does not enable, disable, reset, or reconfigure any adapter.
    #>
    [CmdletBinding()]
    param()

    foreach ($adapter in @(Invoke-PrimeNetworkAdapterQuery)) {
        $driverVersion = Get-PrimeFirstNetworkProperty `
            -InputObject $adapter `
            -Name @('DriverVersion')
        $pnpDeviceId = Get-PrimeFirstNetworkProperty `
            -InputObject $adapter `
            -Name @('PnPDeviceID', 'PnPDeviceId')

        [pscustomobject]@{
            Name            = Get-PrimeFirstNetworkProperty `
                -InputObject $adapter `
                -Name @('Name', 'NetConnectionID')
            InterfaceAlias  = Get-PrimeFirstNetworkProperty `
                -InputObject $adapter `
                -Name @('InterfaceAlias', 'Name', 'NetConnectionID')
            InterfaceIndex  = Get-PrimeFirstNetworkProperty `
                -InputObject $adapter `
                -Name @('InterfaceIndex', 'ifIndex', 'Index')
            Description     = Get-PrimeFirstNetworkProperty `
                -InputObject $adapter `
                -Name @('InterfaceDescription', 'Description')
            MacAddress      = Get-PrimeFirstNetworkProperty `
                -InputObject $adapter `
                -Name @('MacAddress', 'MACAddress')
            Status          = Get-PrimeFirstNetworkProperty `
                -InputObject $adapter `
                -Name @('Status', 'NetConnectionStatus')
            LinkSpeed       = Get-PrimeNetworkProperty `
                -InputObject $adapter `
                -Name 'LinkSpeed'
            DriverPresent   = (
                -not [string]::IsNullOrWhiteSpace([string]$driverVersion) -or
                -not [string]::IsNullOrWhiteSpace([string]$pnpDeviceId)
            )
            DriverVersion   = $driverVersion
            DriverDate      = Get-PrimeNetworkProperty `
                -InputObject $adapter `
                -Name 'DriverDate'
            DriverProvider  = Get-PrimeNetworkProperty `
                -InputObject $adapter `
                -Name 'DriverProvider'
            PnPDeviceId     = $pnpDeviceId
            HardwareInterface = Get-PrimeNetworkProperty `
                -InputObject $adapter `
                -Name 'HardwareInterface'
            Virtual         = Get-PrimeNetworkProperty `
                -InputObject $adapter `
                -Name 'Virtual'
        }
    }
}


function Get-PrimeIPConfiguration {
    <#
    .SYNOPSIS
    Returns normalized IP configuration without changing network state.
    #>
    [CmdletBinding()]
    param()

    foreach ($configuration in @(Invoke-PrimeIPConfigurationQuery)) {
        $dnsValue = Get-PrimeFirstNetworkProperty `
            -InputObject $configuration `
            -Name @('DNSServer', 'DNSServerSearchOrder')

        $ipv4Value = Get-PrimeNetworkProperty `
            -InputObject $configuration `
            -Name 'IPv4Address'
        $ipv6Value = Get-PrimeNetworkProperty `
            -InputObject $configuration `
            -Name 'IPv6Address'
        if ($null -eq $ipv4Value -and $null -eq $ipv6Value) {
            $combinedAddresses = ConvertTo-PrimeNetworkValueArray `
                -Value (Get-PrimeNetworkProperty `
                    -InputObject $configuration `
                    -Name 'IPAddress')
            $ipv4Value = @($combinedAddresses | Where-Object { $_ -notmatch ':' })
            $ipv6Value = @($combinedAddresses | Where-Object { $_ -match ':' })
        }

        $ipv4GatewayValue = Get-PrimeNetworkProperty `
            -InputObject $configuration `
            -Name 'IPv4DefaultGateway'
        $ipv6GatewayValue = Get-PrimeNetworkProperty `
            -InputObject $configuration `
            -Name 'IPv6DefaultGateway'
        if ($null -eq $ipv4GatewayValue -and $null -eq $ipv6GatewayValue) {
            $combinedGateways = ConvertTo-PrimeNetworkValueArray `
                -Value (Get-PrimeNetworkProperty `
                    -InputObject $configuration `
                    -Name 'DefaultIPGateway')
            $ipv4GatewayValue = @($combinedGateways | Where-Object { $_ -notmatch ':' })
            $ipv6GatewayValue = @($combinedGateways | Where-Object { $_ -match ':' })
        }

        $ipv4Interface = Get-PrimeNetworkProperty `
            -InputObject $configuration `
            -Name 'NetIPv4Interface'
        $dhcpEnabled = Get-PrimeNetworkProperty `
            -InputObject $configuration `
            -Name 'DHCPEnabled'
        if ($null -eq $dhcpEnabled -and $null -ne $ipv4Interface) {
            $dhcpValue = Get-PrimeNetworkProperty `
                -InputObject $ipv4Interface `
                -Name 'Dhcp'
            if ($null -ne $dhcpValue) {
                $dhcpEnabled = [string]$dhcpValue -eq 'Enabled'
            }
        }

        [pscustomobject]@{
            InterfaceAlias = Get-PrimeFirstNetworkProperty `
                -InputObject $configuration `
                -Name @('InterfaceAlias', 'Description')
            InterfaceIndex = Get-PrimeFirstNetworkProperty `
                -InputObject $configuration `
                -Name @('InterfaceIndex', 'Index')
            IPv4Addresses   = ConvertTo-PrimeNetworkValueArray `
                -Value $ipv4Value `
                -PropertyName @('IPAddress')
            IPv6Addresses   = ConvertTo-PrimeNetworkValueArray `
                -Value $ipv6Value `
                -PropertyName @('IPAddress')
            IPv4Gateways    = ConvertTo-PrimeNetworkValueArray `
                -Value $ipv4GatewayValue `
                -PropertyName @('NextHop')
            IPv6Gateways    = ConvertTo-PrimeNetworkValueArray `
                -Value $ipv6GatewayValue `
                -PropertyName @('NextHop')
            DnsServers      = ConvertTo-PrimeNetworkValueArray `
                -Value $dnsValue `
                -PropertyName @('ServerAddresses')
            DhcpEnabled     = $dhcpEnabled
        }
    }
}


function Test-PrimeNetworkConnectivity {
    <#
    .SYNOPSIS
    Tests connectivity to an explicitly supplied target.

    .DESCRIPTION
    Sends a limited Test-Connection probe only when called. Startup inventory
    never performs network traffic or assumes a public endpoint.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Target,

        [ValidateRange(1, 10)]
        [int]$Count = 1,

        [ValidateRange(100, 10000)]
        [int]$TimeoutMilliseconds = 750
    )

    try {
        $reachable = Invoke-PrimeConnectivityTest `
            -Target $Target `
            -Count $Count `
            -TimeoutMilliseconds $TimeoutMilliseconds

        return [pscustomobject]@{
            Target      = $Target
            Reachable   = [bool]$reachable
            TestedAtUtc = Get-PrimeUtcNow
            Error       = $null
        }
    }
    catch {
        return [pscustomobject]@{
            Target      = $Target
            Reachable   = $false
            TestedAtUtc = Get-PrimeUtcNow
            Error       = $_.Exception.Message
        }
    }
}

function Test-PrimeUsableIPv4Address {
    [CmdletBinding()]
    param ([AllowNull()][object]$Address)

    $parsed = [Net.IPAddress]::None
    if (-not [Net.IPAddress]::TryParse([string]$Address, [ref]$parsed)) {
        return $false
    }
    return $parsed.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork -and
        -not $parsed.Equals([Net.IPAddress]::Any) -and
        -not $parsed.Equals([Net.IPAddress]::Loopback) -and
        -not ([string]$parsed).StartsWith('169.254.')
}

function Resolve-PrimeNetworkConnectivityState {
    <# .SYNOPSIS Classifies independently collected network evidence. #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$Inventory,
        [object[]]$GatewayTests = @(),
        [object[]]$ExternalTests = @(),
        [AllowNull()][object]$DnsTest = $null
    )

    $adapters = @($Inventory.Adapters)
    $configurations = @($Inventory.IPConfigurations)
    $configuration = @($configurations | Where-Object {
            @(Get-PrimeNetworkProperty $_ 'IPv4Addresses' | Where-Object {
                    Test-PrimeUsableIPv4Address $_
                }).Count -gt 0
        } | Select-Object -First 1)
    $primaryIpv4 = $null
    $gateway = $null
    if ($configuration.Count -eq 1) {
        $primaryIpv4 = @(Get-PrimeNetworkProperty `
                $configuration[0] 'IPv4Addresses' | Where-Object {
                Test-PrimeUsableIPv4Address $_
            } | Select-Object -First 1)[0]
        $gateway = @(Get-PrimeNetworkProperty `
                $configuration[0] 'IPv4Gateways' | Where-Object {
                Test-PrimeUsableIPv4Address $_
            } | Select-Object -First 1)[0]
    }
    $adapter = @($adapters | Where-Object {
            $configuration.Count -eq 1 -and
            ((Get-PrimeNetworkProperty $_ 'InterfaceIndex') -eq
                (Get-PrimeNetworkProperty $configuration[0] 'InterfaceIndex') -or
                [string](Get-PrimeNetworkProperty $_ 'InterfaceAlias') -eq
                [string](Get-PrimeNetworkProperty $configuration[0] 'InterfaceAlias'))
        } | Select-Object -First 1)
    if ($adapter.Count -eq 0) {
        $adapter = @($adapters | Where-Object {
                [string](Get-PrimeNetworkProperty $_ 'Status') -match
                    '^(?i)up|connected|2$'
            } | Select-Object -First 1)
    }
    if ($adapter.Count -eq 0) { $adapter = @($adapters | Select-Object -First 1) }

    $transport = $null
    if ($adapter.Count -eq 1) {
        $adapterText = '{0} {1} {2}' -f
            (Get-PrimeNetworkProperty $adapter[0] 'Name'),
            (Get-PrimeNetworkProperty $adapter[0] 'InterfaceAlias'),
            (Get-PrimeNetworkProperty $adapter[0] 'Description')
        $transport = if ($adapterText -match '(?i)wi-?fi|wireless|802\.11') {
            'WIFI'
        }
        else { 'WIRED' }
    }
    $gatewayReachable = @($GatewayTests | Where-Object Reachable).Count -gt 0
    $externalReachable = @($ExternalTests | Where-Object Reachable).Count -gt 0
    $dnsSucceeded = $null -ne $DnsTest -and [bool]$DnsTest.Succeeded
    $state = if ($adapters.Count -eq 0) { 'OFFLINE' }
    elseif ([string]::IsNullOrWhiteSpace([string]$primaryIpv4) -or
            [string]::IsNullOrWhiteSpace([string]$gateway)) { 'LINK_ONLY' }
    elseif ($externalReachable -and $dnsSucceeded) { 'INTERNET' }
    elseif ($externalReachable -or -not $gatewayReachable) { 'LIMITED' }
    else { 'LOCAL' }

    return [pscustomobject][ordered]@{
        State = $state
        Transport = $transport
        PrimaryIPv4 = $primaryIpv4
        DefaultGateway = $gateway
        AdapterUsable = $adapter.Count -eq 1
        IpConfigured = -not [string]::IsNullOrWhiteSpace([string]$primaryIpv4)
        DefaultRoutePresent = -not [string]::IsNullOrWhiteSpace([string]$gateway)
        GatewayReachable = $gatewayReachable
        ExternalConnectivity = $externalReachable
        DnsResolution = $dnsSucceeded
        TestedAtUtc = Get-PrimeUtcNow
        ExternalTargetsTested = @($ExternalTests | ForEach-Object { $_.Target })
        DnsName = if ($null -eq $DnsTest) { $null } else { $DnsTest.Name }
    }
}

function Get-PrimeNetworkConnectivitySnapshot {
    <# .SYNOPSIS Collects a bounded connectivity snapshot for caching by the TUI. #>
    [CmdletBinding()]
    param (
        [string[]]$ExternalTarget = @('1.1.1.1', '8.8.8.8'),
        [string]$DnsName = 'www.microsoft.com',
        [ValidateRange(100, 10000)][int]$TimeoutMilliseconds = 750
    )

    $inventory = Get-PrimeNetworkInventory
    $gateways = @($inventory.IPConfigurations | ForEach-Object {
            @($_.IPv4Gateways)
        } | Where-Object { Test-PrimeUsableIPv4Address $_ } |
        Select-Object -Unique)
    $gatewayTests = @($gateways | ForEach-Object {
            Test-PrimeNetworkConnectivity -Target $_ -Count 1 `
                -TimeoutMilliseconds $TimeoutMilliseconds
        })
    $externalTests = @($ExternalTarget | Select-Object -Unique | ForEach-Object {
            Test-PrimeNetworkConnectivity -Target $_ -Count 1 `
                -TimeoutMilliseconds $TimeoutMilliseconds
        })
    $dns = Test-PrimeDnsResolution -Name $DnsName
    $connectivity = Resolve-PrimeNetworkConnectivityState `
        -Inventory $inventory `
        -GatewayTests $gatewayTests `
        -ExternalTests $externalTests `
        -DnsTest $dns
    return [pscustomobject][ordered]@{
        Inventory = $inventory
        Connectivity = $connectivity
        GatewayTests = $gatewayTests
        ExternalTests = $externalTests
        DnsTest = $dns
    }
}


function Get-PrimeNetworkInventory {
    <#
    .SYNOPSIS
    Returns a point-in-time read-only adapter and IP inventory.
    #>
    [CmdletBinding()]
    param()

    $adapterProvider = $null
    if (Test-PrimeNetworkCommand -Name 'Get-NetAdapter') {
        $adapterProvider = 'NetAdapter'
    }
    elseif (Test-PrimeNetworkCommand -Name 'Get-CimInstance') {
        $adapterProvider = 'CIM'
    }

    $ipProvider = $null
    if (Test-PrimeNetworkCommand -Name 'Get-NetIPConfiguration') {
        $ipProvider = 'NetTCPIP'
    }
    elseif (Test-PrimeNetworkCommand -Name 'Get-CimInstance') {
        $ipProvider = 'CIM'
    }

    $adapters = @(Get-PrimeNetworkAdapter)
    $ipConfigurations = @(Get-PrimeIPConfiguration)
    $capabilityState = 'Available'
    $capabilityReason = 'AdapterAndIpConfigurationDetected'
    $warnings = New-Object System.Collections.Generic.List[string]
    if ($null -eq $adapterProvider -and $null -eq $ipProvider) {
        $capabilityState = 'Unavailable'
        $capabilityReason = 'InventoryProvidersUnavailable'
        $warnings.Add('No supported network inventory provider is available.')
    }
    elseif ($adapters.Count -eq 0) {
        $capabilityState = 'Unavailable'
        $capabilityReason = 'NoAdaptersDetected'
        $warnings.Add('Network inventory succeeded, but no network adapters were detected.')
    }
    elseif ($ipConfigurations.Count -eq 0) {
        $capabilityState = 'Degraded'
        $capabilityReason = 'NoIpConfigurationDetected'
        $warnings.Add('Network adapters were detected, but no usable IP configuration is present.')
    }
    $hardwareCandidates = @()
    $hardwareCandidateError = $null
    if ($capabilityState -ne 'Available' -and $null -ne $adapterProvider) {
        try { $hardwareCandidates = @(Get-PrimeNetworkHardwareCandidate) }
        catch {
            $hardwareCandidateError = $_.Exception.Message
            $warnings.Add("Likely network hardware IDs could not be enumerated: $hardwareCandidateError")
        }
    }

    return [pscustomobject][ordered]@{
        DetectedAtUtc       = Get-PrimeUtcNow
        CommandStatus       = 'Succeeded'
        CapabilityState     = $capabilityState
        CapabilityReason    = $capabilityReason
        IsUsable            = $capabilityState -eq 'Available'
        AdapterProvider     = $adapterProvider
        IPProvider          = $ipProvider
        Adapters            = $adapters
        IPConfigurations    = $ipConfigurations
        HardwareCandidates  = $hardwareCandidates
        HardwareCandidateError = $hardwareCandidateError
        Warnings            = $warnings.ToArray()
    }
}

function Invoke-PrimeNetworkHardwareQuery {
    [CmdletBinding()]
    param()

    $getCim = Get-Command -Name 'Get-CimInstance' -ErrorAction SilentlyContinue
    if ($null -ne $getCim) {
        & $getCim -ClassName 'Win32_PnPEntity' -ErrorAction Stop
        return
    }
    $getWmi = Get-Command -Name 'Get-WmiObject' -ErrorAction SilentlyContinue
    if ($null -ne $getWmi) {
        & $getWmi -Class 'Win32_PnPEntity' -ErrorAction Stop
    }
}

function Get-PrimeNetworkHardwareCandidate {
    <#
    .SYNOPSIS Finds likely network devices, including PCI devices missing drivers.
    #>
    [CmdletBinding()]
    param()

    foreach ($device in @(Invoke-PrimeNetworkHardwareQuery)) {
        $instanceId = Get-PrimeFirstNetworkProperty $device `
            @('PNPDeviceID', 'InstanceId')
        $class = Get-PrimeFirstNetworkProperty $device @('PNPClass', 'Class')
        $name = Get-PrimeFirstNetworkProperty $device @('Name', 'FriendlyName')
        $problemCode = Get-PrimeFirstNetworkProperty $device `
            @('ConfigManagerErrorCode', 'ProblemCode')
        $hardwareIds = @(ConvertTo-PrimeNetworkValueArray `
            (Get-PrimeFirstNetworkProperty $device `
                @('HardwareID', 'HardwareIds')))
        $compatibleIds = @(ConvertTo-PrimeNetworkValueArray `
            (Get-PrimeFirstNetworkProperty $device `
                @('CompatibleID', 'CompatibleIds')))
        if ($hardwareIds.Count -eq 0 -and
                -not [string]::IsNullOrWhiteSpace([string]$instanceId)) {
            $hardwareIds = @([string]$instanceId)
        }
        $allIds = @($hardwareIds) + @($compatibleIds)
        $classEvidence = [string]$class -match '(?i)^net$' -or
            @($allIds | Where-Object { $_ -match '(?i)PCI\\CC_02' }).Count -gt 0
        $nameEvidence = [string]$name -match `
            '(?i)network|ethernet|wireless|wi-?fi|802\.11'
        $missingPciDriver = [string]$instanceId -match '(?i)^PCI\\' -and
            [string]$problemCode -eq '28'
        if (-not ($classEvidence -or $nameEvidence -or $missingPciDriver)) {
            continue
        }
        [pscustomobject][ordered]@{
            Name = $name
            InstanceId = $instanceId
            Class = $class
            Status = Get-PrimeNetworkProperty $device 'Status'
            ProblemCode = $problemCode
            HardwareIds = $hardwareIds
            CompatibleIds = $compatibleIds
            Likelihood = $(if ($classEvidence -or $nameEvidence) {
                    'LikelyNetworkAdapter'
                }
                else { 'PossibleUnclassifiedPciDevice' })
        }
    }
}

function Invoke-PrimePnpRediscovery {
    [CmdletBinding()]
    param()
    $command = Get-Command -Name 'pnputil.exe' -ErrorAction SilentlyContinue
    if ($null -eq $command) {
        return [pscustomobject][ordered]@{
            Attempted=$false; Succeeded=$false; Mechanism=$null
            Detail='pnputil.exe is unavailable; explicit PnP rescan was not attempted.'
        }
    }
    $output = @(& $command.Source '/scan-devices' 2>&1)
    return [pscustomobject][ordered]@{
        Attempted=$true; Succeeded=$LASTEXITCODE -eq 0; Mechanism='PnPUtil'
        Detail=(@($output | ForEach-Object { [string]$_ }) -join ' ').Trim()
    }
}

function Invoke-PrimeNetworkInitialization {
    [CmdletBinding()]
    param()
    $command = Get-Command -Name 'wpeutil.exe' -ErrorAction SilentlyContinue
    if ($null -eq $command) {
        return [pscustomobject][ordered]@{
            Attempted=$false; Succeeded=$false; Mechanism=$null
            Detail='wpeutil.exe is unavailable; WinPE network initialization was not attempted.'
        }
    }
    $output = @(& $command.Source 'InitializeNetwork' 2>&1)
    return [pscustomobject][ordered]@{
        Attempted=$true; Succeeded=$LASTEXITCODE -eq 0
        Mechanism='WpeUtilInitializeNetwork'
        Detail=(@($output | ForEach-Object { [string]$_ }) -join ' ').Trim()
    }
}

function Invoke-PrimeDhcpRenewal {
    [CmdletBinding()]
    param()
    $command = Get-Command -Name 'ipconfig.exe' -ErrorAction SilentlyContinue
    if ($null -eq $command) {
        return [pscustomobject][ordered]@{
            Attempted=$false; Succeeded=$false; Mechanism=$null
            Detail='ipconfig.exe is unavailable; DHCP renewal was not attempted.'
        }
    }
    $output = @(& $command.Source '/renew' 2>&1)
    return [pscustomobject][ordered]@{
        Attempted=$true; Succeeded=$LASTEXITCODE -eq 0
        Mechanism='IpConfigRenew'
        Detail=(@($output | ForEach-Object { [string]$_ }) -join ' ').Trim()
    }
}

function Get-PrimeWirelessAdapter {
    [CmdletBinding()]
    param ([object[]]$Adapter = @((Get-PrimeNetworkAdapter)))

    return @($Adapter | Where-Object {
            $text = @(
                Get-PrimeNetworkProperty $_ 'Name'
                Get-PrimeNetworkProperty $_ 'InterfaceAlias'
                Get-PrimeNetworkProperty $_ 'Description'
            ) -join ' '
            $text -match '(?i)wireless|wi-?fi|802\.11|wlan'
        })
}

function Get-PrimeWifiNetwork {
    <# .SYNOPSIS Discovers visible Wi-Fi SSIDs without associating. #>
    [CmdletBinding()]
    param()

    $netsh = Get-Command -Name 'netsh.exe' -ErrorAction SilentlyContinue
    if ($null -eq $netsh) {
        return [pscustomobject][ordered]@{
            Available=$false; Networks=@(); Error='netsh.exe is unavailable.'
        }
    }
    $output = @(& $netsh.Source 'wlan' 'show' 'networks' 'mode=bssid' 2>&1)
    if ($LASTEXITCODE -ne 0) {
        return [pscustomobject][ordered]@{
            Available=$false; Networks=@(); Error=(@($output) -join ' ').Trim()
        }
    }
    $networks = @($output | ForEach-Object { [string]$_ } | ForEach-Object {
            if ($_ -match '^\s*SSID\s+\d+\s*:\s*(.+?)\s*$') {
                $Matches[1]
            }
        } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
        Select-Object -Unique)
    return [pscustomobject][ordered]@{
        Available=$true; Networks=$networks; Error=$null
    }
}

function Invoke-PrimeWifiAssociation {
    <#
    .SYNOPSIS Associates to one technician-selected WPA2-Personal or open SSID.
    .DESCRIPTION The passphrase is written only to a temporary WinPE profile,
    never returned or logged, and the temporary file is removed in a finally block.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Ssid,
        [Security.SecureString]$Passphrase
    )

    $netsh = Get-Command -Name 'netsh.exe' -ErrorAction SilentlyContinue
    if ($null -eq $netsh) { throw 'netsh.exe is unavailable for Wi-Fi association.' }
    # WinPE can list per-user profiles but may reject them when connecting.
    $profileScope = if (Test-Path -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT') { 'all' } else { 'current' }
    $pointer = [IntPtr]::Zero
    $plain = $null
    $profilePath = Join-Path ([IO.Path]::GetTempPath()) `
        ('recovery-wifi-{0}.xml' -f [Guid]::NewGuid().ToString('N'))
    try {
        if ($null -ne $Passphrase) {
            $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Passphrase)
            $plain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
        }
        $escapedSsid = [Security.SecurityElement]::Escape($Ssid)
        $ssidHex = -join ([Text.Encoding]::UTF8.GetBytes($Ssid) |
            ForEach-Object { $_.ToString('X2') })
        if ([string]::IsNullOrEmpty($plain)) {
            $security = '<authEncryption><authentication>open</authentication><encryption>none</encryption><useOneX>false</useOneX></authEncryption>'
        }
        else {
            $escapedKey = [Security.SecurityElement]::Escape($plain)
            $security = '<authEncryption><authentication>WPA2PSK</authentication><encryption>AES</encryption><useOneX>false</useOneX></authEncryption><sharedKey><keyType>passPhrase</keyType><protected>false</protected><keyMaterial>' + $escapedKey + '</keyMaterial></sharedKey>'
        }
        $xml = '<?xml version="1.0"?><WLANProfile xmlns="http://www.microsoft.com/networking/WLAN/profile/v1"><name>' + $escapedSsid + '</name><SSIDConfig><SSID><hex>' + $ssidHex + '</hex><name>' + $escapedSsid + '</name></SSID><nonBroadcast>false</nonBroadcast></SSIDConfig><connectionType>ESS</connectionType><connectionMode>manual</connectionMode><MSM><security>' + $security + '</security></MSM></WLANProfile>'
        [IO.File]::WriteAllText($profilePath, $xml, [Text.Encoding]::UTF8)
        $addOutput = @(& $netsh.Source 'wlan' 'add' 'profile' `
                "filename=$profilePath" "user=$profileScope" 2>&1)
        if ($LASTEXITCODE -ne 0) {
            throw "Wi-Fi profile creation failed: $(@($addOutput) -join ' ')"
        }
        $connectOutput = @(& $netsh.Source 'wlan' 'connect' `
                "name=$Ssid" 2>&1)
        return [pscustomobject][ordered]@{
            Attempted=$true; Succeeded=$LASTEXITCODE -eq 0; Ssid=$Ssid
            Mechanism='NetshWlan'; Detail=(@($connectOutput) -join ' ').Trim()
        }
    }
    finally {
        $plain = $null
        $escapedKey = $null
        $security = $null
        $xml = $null
        if ($pointer -ne [IntPtr]::Zero) {
            [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)
        }
        if ([IO.File]::Exists($profilePath)) { [IO.File]::Delete($profilePath) }
    }
}

function Invoke-PrimeWifiDiscovery {
    <#
    .SYNOPSIS Prepares a newly loaded NIC and discovers wireless networks.
    #>
    [CmdletBinding()]
    param()

    $pnp = Invoke-PrimePnpRediscovery
    $initialization = Invoke-PrimeNetworkInitialization
    $adapters = @(Get-PrimeNetworkAdapter)
    $wireless = @(Get-PrimeWirelessAdapter -Adapter $adapters)
    $scan = if ($wireless.Count -gt 0) { Get-PrimeWifiNetwork } else {
        [pscustomobject][ordered]@{
            Available=$false; Networks=@(); Error=$null
        }
    }
    return [pscustomobject][ordered]@{
        PnpRediscovery = $pnp
        NetworkInitialization = $initialization
        Adapters = $adapters
        WirelessAdapters = $wireless
        IsWireless = $wireless.Count -gt 0
        Available = [bool]$scan.Available
        CapabilityReason = $(if ([bool]$scan.Available) {
                'WlanCommandsAvailable'
            }
            elseif ($wireless.Count -eq 0) { 'NoWirelessAdapterDetected' }
            else { 'WlanCommandsUnavailable' })
        Networks = @($scan.Networks)
        Error = $scan.Error
    }
}

function Test-PrimeDnsResolution {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Name,
        [ValidateRange(100, 10000)][int]$TimeoutMilliseconds = 1000
    )
    try {
        $pending = [Net.Dns]::BeginGetHostAddresses($Name, $null, $null)
        if (-not $pending.AsyncWaitHandle.WaitOne($TimeoutMilliseconds)) {
            return [pscustomobject][ordered]@{
                Name=$Name; Succeeded=$false; Addresses=@()
                Error="DNS resolution exceeded ${TimeoutMilliseconds}ms."
            }
        }
        $addresses = @([Net.Dns]::EndGetHostAddresses($pending) | ForEach-Object {
                $_.IPAddressToString
            })
        return [pscustomobject][ordered]@{
            Name=$Name; Succeeded=$addresses.Count -gt 0
            Addresses=$addresses; Error=$null
        }
    }
    catch {
        return [pscustomobject][ordered]@{
            Name=$Name; Succeeded=$false; Addresses=@()
            Error=$_.Exception.Message
        }
    }
}

function Invoke-PrimeNicRecovery {
    <#
    .SYNOPSIS Completes post-drvload NIC rediscovery and validation.
    .DESCRIPTION
    The supplied driver result must come from verified automatic recovery or
    the separately confirmed explicit drvload workflow. This function does not
    select, download, or load an INF.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$DriverLoadResult,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ConnectivityTarget,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DnsName,
        [string]$WifiSsid,
        [Security.SecureString]$WifiPassphrase
    )

    if ([string]$DriverLoadResult.Status -notin @(
            'Succeeded', 'SucceededWithWarnings')) {
        throw 'NIC recovery requires a successful verified driver-load result.'
    }
    $before = Get-PrimeNetworkInventory
    $hardwareBefore = @(Get-PrimeNetworkHardwareCandidate)
    $pnp = Invoke-PrimePnpRediscovery
    $initialization = Invoke-PrimeNetworkInitialization
    $postInitializationAdapters = @(Get-PrimeNetworkAdapter)
    $wirelessAdapters = @(Get-PrimeWirelessAdapter `
            -Adapter $postInitializationAdapters)
    $wifi = $null
    if ($wirelessAdapters.Count -gt 0 -and
            -not [string]::IsNullOrWhiteSpace($WifiSsid)) {
        $wifi = Invoke-PrimeWifiAssociation -Ssid $WifiSsid `
            -Passphrase $WifiPassphrase
    }
    $dhcp = Invoke-PrimeDhcpRenewal
    $after = Get-PrimeNetworkInventory
    $hardwareAfter = @(Get-PrimeNetworkHardwareCandidate)
    $dns = Test-PrimeDnsResolution -Name $DnsName -TimeoutMilliseconds 1000
    $externalTargets = @($ConnectivityTarget, '8.8.8.8' | Select-Object -Unique)
    $connectivityTests = @($externalTargets | ForEach-Object {
            Test-PrimeNetworkConnectivity -Target $_ -Count 1 `
                -TimeoutMilliseconds 750
        })
    $connectivity = @($connectivityTests | Select-Object -First 1)[0]
    $gatewayTests = @($after.IPConfigurations | ForEach-Object {
            @($_.IPv4Gateways)
        } | Where-Object { Test-PrimeUsableIPv4Address $_ } |
        Select-Object -Unique | ForEach-Object {
            Test-PrimeNetworkConnectivity -Target $_ -Count 1 `
                -TimeoutMilliseconds 750
        })
    $connectivityState = Resolve-PrimeNetworkConnectivityState `
        -Inventory $after `
        -GatewayTests $gatewayTests `
        -ExternalTests $connectivityTests `
        -DnsTest $dns
    $targetHardwareIds = @(Get-PrimeNetworkProperty `
            $DriverLoadResult 'HardwareIds' | Where-Object {
            -not [string]::IsNullOrWhiteSpace([string]$_)
        })
    $targetDevices = @($hardwareAfter | Where-Object {
            $deviceIds = @(
                @(Get-PrimeNetworkProperty $_ 'HardwareIds')
                @(Get-PrimeNetworkProperty $_ 'CompatibleIds')
                [string](Get-PrimeNetworkProperty $_ 'InstanceId')
            )
            @($targetHardwareIds | Where-Object {
                    $targetId = [string]$_
                    @($deviceIds | Where-Object {
                            -not [string]::IsNullOrWhiteSpace([string]$_) -and
                            ([string]$_).StartsWith($targetId,
                                [StringComparison]::OrdinalIgnoreCase)
                        }).Count -gt 0
                }).Count -gt 0
        })
    $evaluatedDevices = if ($targetHardwareIds.Count -gt 0) {
        $targetDevices
    }
    else { $hardwareAfter }
    $targetAdapters = @($after.Adapters | Where-Object {
            $pnpId = [string](Get-PrimeNetworkProperty $_ 'PnPDeviceId')
            @($targetHardwareIds | Where-Object {
                    $pnpId.StartsWith([string]$_,
                        [StringComparison]::OrdinalIgnoreCase)
                }).Count -gt 0
        })
    $problemDevices = @($evaluatedDevices | Where-Object {
            $code = [string](Get-PrimeNetworkProperty $_ 'ProblemCode')
            -not [string]::IsNullOrWhiteSpace($code) -and $code -ne '0'
        })
    $functionalDevices = @($evaluatedDevices | Where-Object {
            $code = [string](Get-PrimeNetworkProperty $_ 'ProblemCode')
            $deviceStatus = [string](Get-PrimeNetworkProperty $_ 'Status')
            ([string]::IsNullOrWhiteSpace($code) -or $code -eq '0') -and
            $deviceStatus -notmatch '^(?i)error|degraded|unknown$'
        })
    $deviceFunctional = if ($targetHardwareIds.Count -gt 0) {
        $functionalDevices.Count -gt 0 -or $targetAdapters.Count -gt 0
    }
    else {
        $functionalDevices.Count -gt 0 -or
            (@($after.Adapters).Count -gt 0 -and $problemDevices.Count -eq 0)
    }
    $device = @($functionalDevices + $problemDevices | Select-Object -First 1)
    $deviceName = if ($device.Count -eq 1) {
            [string](Get-PrimeNetworkProperty $device[0] 'Name')
        }
        elseif (@($after.Adapters).Count -gt 0) {
            [string](Get-PrimeNetworkProperty $after.Adapters[0] 'Description')
        }
        elseif ($hardwareBefore.Count -gt 0) {
            [string](Get-PrimeNetworkProperty $hardwareBefore[0] 'Name')
        }
        else { 'Unknown network device' }
    $pnpCode = if ($device.Count -eq 1) {
        Get-PrimeNetworkProperty $device[0] 'ProblemCode'
    } else { $null }
    $time = $null
    if ($deviceFunctional -and $connectivityState.State -eq 'INTERNET') {
        $time = Initialize-PrimeTime -Configuration @{
            Time = @{ NetworkSynchronizationEnabled = $true }
        } -Force
    }
    $recoveryState = if (-not $deviceFunctional) {
        'DRIVER_LOADED_DEVICE_FAILED'
    }
    elseif ($connectivityState.State -eq 'INTERNET') {
        'NETWORK_ADAPTER_RECOVERED'
    }
    else { 'DEVICE_FUNCTIONAL_NETWORK_NOT_CONNECTED' }
    return [pscustomobject][ordered]@{
        CompletedAtUtc = Get-PrimeUtcNow
        DriverLoadStatus = [string]$DriverLoadResult.Status
        DriverPackageLoaded = $true
        DeviceFunctional = $deviceFunctional
        NetworkConfigured = [bool]$connectivityState.IpConfigured -and
            [bool]$connectivityState.DefaultRoutePresent
        NetworkConnected = $connectivityState.State -eq 'INTERNET'
        PrimeState = $recoveryState
        Device = $deviceName
        PnPCode = $pnpCode
        BeforeInventory = $before
        HardwareCandidates = $hardwareBefore
        HardwareAfter = $hardwareAfter
        PnpRediscovery = $pnp
        NetworkInitialization = $initialization
        WirelessAdapters = $wirelessAdapters
        WifiAssociation = $wifi
        DhcpRenewal = $dhcp
        AfterInventory = $after
        DnsTest = $dns
        ConnectivityTest = $connectivity
        ConnectivityTests = $connectivityTests
        GatewayTests = $gatewayTests
        Connectivity = $connectivityState
        Time = $time
        TimestampConfidenceUpgraded = $null -ne $time -and
            [bool]$time.TimestampsTrusted
    }
}


function Initialize-PrimeNetworking {
    <#
    .SYNOPSIS
    Inventories networking and automatically synchronizes untrusted runtime time.
    #>
    [CmdletBinding()]
    param([AllowNull()][System.Collections.IDictionary]$Configuration)

    $inventory = Get-PrimeNetworkInventory
    if ($inventory.IsUsable -and -not (Get-PrimeTimeStatus).SynchronizationSucceeded) {
        # Time initialization detects network availability and respects the
        # profile's synchronization policy. Offline startup never waits.
        [void](Initialize-PrimeTime -Configuration $Configuration -Force)
    }
    return $inventory
}


Export-ModuleMember -Function @(
    'Get-PrimeIPConfiguration'
    'Get-PrimeNetworkAdapter'
    'Get-PrimeNetworkConnectivitySnapshot'
    'Get-PrimeNetworkHardwareCandidate'
    'Get-PrimeNetworkInventory'
    'Get-PrimeWifiNetwork'
    'Get-PrimeWirelessAdapter'
    'Initialize-PrimeNetworking'
    'Invoke-PrimeNicRecovery'
    'Invoke-PrimeWifiAssociation'
    'Invoke-PrimeWifiDiscovery'
    'Resolve-PrimeNetworkConnectivityState'
    'Test-PrimeNetworkConnectivity'
)
