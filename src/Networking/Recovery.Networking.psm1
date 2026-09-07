#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$timeModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Core/Time/Recovery.Time.psd1'
Import-Module $timeModule -ErrorAction Stop


function Get-RecoveryNetworkProperty {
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


function Get-RecoveryFirstNetworkProperty {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$InputObject,

        [Parameter(Mandatory)]
        [string[]]$Name
    )

    foreach ($propertyName in $Name) {
        $value = Get-RecoveryNetworkProperty `
            -InputObject $InputObject `
            -Name $propertyName
        if ($null -ne $value -and
                -not [string]::IsNullOrWhiteSpace([string]$value)) {
            return $value
        }
    }

    return $null
}


function ConvertTo-RecoveryNetworkValueArray {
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
            $resolved = Get-RecoveryNetworkProperty `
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


function Test-RecoveryNetworkCommand {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Name
    )

    return $null -ne (Get-Command -Name $Name -ErrorAction SilentlyContinue)
}


function Invoke-RecoveryNetworkAdapterQuery {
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


function Invoke-RecoveryIPConfigurationQuery {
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


function Invoke-RecoveryConnectivityTest {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Target,

        [Parameter(Mandatory)]
        [int]$Count
    )

    $testConnection = Get-Command `
        -Name 'Test-Connection' `
        -ErrorAction SilentlyContinue
    if ($null -eq $testConnection) {
        throw 'Test-Connection is not available in this runtime.'
    }

    if ($testConnection.Parameters.ContainsKey('ComputerName')) {
        return [bool] (& $testConnection `
                -ComputerName $Target `
                -Count $Count `
                -Quiet `
                -ErrorAction Stop)
    }

    return [bool] (& $testConnection `
            -TargetName $Target `
            -Count $Count `
            -Quiet `
            -ErrorAction Stop)
}


function Get-RecoveryNetworkAdapter {
    <#
    .SYNOPSIS
    Returns a normalized, read-only network-adapter inventory.

    .DESCRIPTION
    Uses NetAdapter cmdlets when present and CIM as a fallback. The function
    does not enable, disable, reset, or reconfigure any adapter.
    #>
    [CmdletBinding()]
    param()

    foreach ($adapter in @(Invoke-RecoveryNetworkAdapterQuery)) {
        $driverVersion = Get-RecoveryFirstNetworkProperty `
            -InputObject $adapter `
            -Name @('DriverVersion')
        $pnpDeviceId = Get-RecoveryFirstNetworkProperty `
            -InputObject $adapter `
            -Name @('PnPDeviceID', 'PnPDeviceId')

        [pscustomobject]@{
            Name            = Get-RecoveryFirstNetworkProperty `
                -InputObject $adapter `
                -Name @('Name', 'NetConnectionID')
            InterfaceAlias  = Get-RecoveryFirstNetworkProperty `
                -InputObject $adapter `
                -Name @('InterfaceAlias', 'Name', 'NetConnectionID')
            InterfaceIndex  = Get-RecoveryFirstNetworkProperty `
                -InputObject $adapter `
                -Name @('InterfaceIndex', 'ifIndex', 'Index')
            Description     = Get-RecoveryFirstNetworkProperty `
                -InputObject $adapter `
                -Name @('InterfaceDescription', 'Description')
            MacAddress      = Get-RecoveryFirstNetworkProperty `
                -InputObject $adapter `
                -Name @('MacAddress', 'MACAddress')
            Status          = Get-RecoveryFirstNetworkProperty `
                -InputObject $adapter `
                -Name @('Status', 'NetConnectionStatus')
            LinkSpeed       = Get-RecoveryNetworkProperty `
                -InputObject $adapter `
                -Name 'LinkSpeed'
            DriverPresent   = (
                -not [string]::IsNullOrWhiteSpace([string]$driverVersion) -or
                -not [string]::IsNullOrWhiteSpace([string]$pnpDeviceId)
            )
            DriverVersion   = $driverVersion
            DriverDate      = Get-RecoveryNetworkProperty `
                -InputObject $adapter `
                -Name 'DriverDate'
            DriverProvider  = Get-RecoveryNetworkProperty `
                -InputObject $adapter `
                -Name 'DriverProvider'
            PnPDeviceId     = $pnpDeviceId
            HardwareInterface = Get-RecoveryNetworkProperty `
                -InputObject $adapter `
                -Name 'HardwareInterface'
            Virtual         = Get-RecoveryNetworkProperty `
                -InputObject $adapter `
                -Name 'Virtual'
        }
    }
}


function Get-RecoveryIPConfiguration {
    <#
    .SYNOPSIS
    Returns normalized IP configuration without changing network state.
    #>
    [CmdletBinding()]
    param()

    foreach ($configuration in @(Invoke-RecoveryIPConfigurationQuery)) {
        $dnsValue = Get-RecoveryFirstNetworkProperty `
            -InputObject $configuration `
            -Name @('DNSServer', 'DNSServerSearchOrder')

        $ipv4Value = Get-RecoveryNetworkProperty `
            -InputObject $configuration `
            -Name 'IPv4Address'
        $ipv6Value = Get-RecoveryNetworkProperty `
            -InputObject $configuration `
            -Name 'IPv6Address'
        if ($null -eq $ipv4Value -and $null -eq $ipv6Value) {
            $combinedAddresses = ConvertTo-RecoveryNetworkValueArray `
                -Value (Get-RecoveryNetworkProperty `
                    -InputObject $configuration `
                    -Name 'IPAddress')
            $ipv4Value = @($combinedAddresses | Where-Object { $_ -notmatch ':' })
            $ipv6Value = @($combinedAddresses | Where-Object { $_ -match ':' })
        }

        $ipv4GatewayValue = Get-RecoveryNetworkProperty `
            -InputObject $configuration `
            -Name 'IPv4DefaultGateway'
        $ipv6GatewayValue = Get-RecoveryNetworkProperty `
            -InputObject $configuration `
            -Name 'IPv6DefaultGateway'
        if ($null -eq $ipv4GatewayValue -and $null -eq $ipv6GatewayValue) {
            $combinedGateways = ConvertTo-RecoveryNetworkValueArray `
                -Value (Get-RecoveryNetworkProperty `
                    -InputObject $configuration `
                    -Name 'DefaultIPGateway')
            $ipv4GatewayValue = @($combinedGateways | Where-Object { $_ -notmatch ':' })
            $ipv6GatewayValue = @($combinedGateways | Where-Object { $_ -match ':' })
        }

        $ipv4Interface = Get-RecoveryNetworkProperty `
            -InputObject $configuration `
            -Name 'NetIPv4Interface'
        $dhcpEnabled = Get-RecoveryNetworkProperty `
            -InputObject $configuration `
            -Name 'DHCPEnabled'
        if ($null -eq $dhcpEnabled -and $null -ne $ipv4Interface) {
            $dhcpValue = Get-RecoveryNetworkProperty `
                -InputObject $ipv4Interface `
                -Name 'Dhcp'
            if ($null -ne $dhcpValue) {
                $dhcpEnabled = [string]$dhcpValue -eq 'Enabled'
            }
        }

        [pscustomobject]@{
            InterfaceAlias = Get-RecoveryFirstNetworkProperty `
                -InputObject $configuration `
                -Name @('InterfaceAlias', 'Description')
            InterfaceIndex = Get-RecoveryFirstNetworkProperty `
                -InputObject $configuration `
                -Name @('InterfaceIndex', 'Index')
            IPv4Addresses   = ConvertTo-RecoveryNetworkValueArray `
                -Value $ipv4Value `
                -PropertyName @('IPAddress')
            IPv6Addresses   = ConvertTo-RecoveryNetworkValueArray `
                -Value $ipv6Value `
                -PropertyName @('IPAddress')
            IPv4Gateways    = ConvertTo-RecoveryNetworkValueArray `
                -Value $ipv4GatewayValue `
                -PropertyName @('NextHop')
            IPv6Gateways    = ConvertTo-RecoveryNetworkValueArray `
                -Value $ipv6GatewayValue `
                -PropertyName @('NextHop')
            DnsServers      = ConvertTo-RecoveryNetworkValueArray `
                -Value $dnsValue `
                -PropertyName @('ServerAddresses')
            DhcpEnabled     = $dhcpEnabled
        }
    }
}


function Test-RecoveryNetworkConnectivity {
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
        [int]$Count = 1
    )

    try {
        $reachable = Invoke-RecoveryConnectivityTest `
            -Target $Target `
            -Count $Count

        return [pscustomobject]@{
            Target      = $Target
            Reachable   = [bool]$reachable
            TestedAtUtc = Get-RecoveryUtcNow
            Error       = $null
        }
    }
    catch {
        return [pscustomobject]@{
            Target      = $Target
            Reachable   = $false
            TestedAtUtc = Get-RecoveryUtcNow
            Error       = $_.Exception.Message
        }
    }
}


function Get-RecoveryNetworkInventory {
    <#
    .SYNOPSIS
    Returns a point-in-time read-only adapter and IP inventory.
    #>
    [CmdletBinding()]
    param()

    $adapterProvider = $null
    if (Test-RecoveryNetworkCommand -Name 'Get-NetAdapter') {
        $adapterProvider = 'NetAdapter'
    }
    elseif (Test-RecoveryNetworkCommand -Name 'Get-CimInstance') {
        $adapterProvider = 'CIM'
    }

    $ipProvider = $null
    if (Test-RecoveryNetworkCommand -Name 'Get-NetIPConfiguration') {
        $ipProvider = 'NetTCPIP'
    }
    elseif (Test-RecoveryNetworkCommand -Name 'Get-CimInstance') {
        $ipProvider = 'CIM'
    }

    $adapters = @(Get-RecoveryNetworkAdapter)
    $ipConfigurations = @(Get-RecoveryIPConfiguration)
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
        try { $hardwareCandidates = @(Get-RecoveryNetworkHardwareCandidate) }
        catch {
            $hardwareCandidateError = $_.Exception.Message
            $warnings.Add("Likely network hardware IDs could not be enumerated: $hardwareCandidateError")
        }
    }

    return [pscustomobject][ordered]@{
        DetectedAtUtc       = Get-RecoveryUtcNow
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

function Invoke-RecoveryNetworkHardwareQuery {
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

function Get-RecoveryNetworkHardwareCandidate {
    <#
    .SYNOPSIS Finds likely network devices, including PCI devices missing drivers.
    #>
    [CmdletBinding()]
    param()

    foreach ($device in @(Invoke-RecoveryNetworkHardwareQuery)) {
        $instanceId = Get-RecoveryFirstNetworkProperty $device `
            @('PNPDeviceID', 'InstanceId')
        $class = Get-RecoveryFirstNetworkProperty $device @('PNPClass', 'Class')
        $name = Get-RecoveryFirstNetworkProperty $device @('Name', 'FriendlyName')
        $problemCode = Get-RecoveryFirstNetworkProperty $device `
            @('ConfigManagerErrorCode', 'ProblemCode')
        $hardwareIds = @(ConvertTo-RecoveryNetworkValueArray `
            (Get-RecoveryFirstNetworkProperty $device `
                @('HardwareID', 'HardwareIds')))
        $compatibleIds = @(ConvertTo-RecoveryNetworkValueArray `
            (Get-RecoveryFirstNetworkProperty $device `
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
            Status = Get-RecoveryNetworkProperty $device 'Status'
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

function Invoke-RecoveryPnpRediscovery {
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

function Invoke-RecoveryNetworkInitialization {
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

function Invoke-RecoveryDhcpRenewal {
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

function Test-RecoveryDnsResolution {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Name)
    try {
        $addresses = @([Net.Dns]::GetHostAddresses($Name) | ForEach-Object {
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

function Invoke-RecoveryNicRecovery {
    <#
    .SYNOPSIS Completes post-drvload NIC rediscovery and validation.
    .DESCRIPTION
    The supplied driver result must come from the separately confirmed drvload
    workflow. This function does not select, download, or load an INF.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$DriverLoadResult,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ConnectivityTarget,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DnsName
    )

    if ([string]$DriverLoadResult.Status -notin @(
            'Succeeded', 'SucceededWithWarnings')) {
        throw 'NIC recovery requires a successful explicitly confirmed driver-load result.'
    }
    $before = Get-RecoveryNetworkInventory
    $hardware = @(Get-RecoveryNetworkHardwareCandidate)
    $pnp = Invoke-RecoveryPnpRediscovery
    $initialization = Invoke-RecoveryNetworkInitialization
    $dhcp = Invoke-RecoveryDhcpRenewal
    $after = Get-RecoveryNetworkInventory
    $dns = Test-RecoveryDnsResolution -Name $DnsName
    $connectivity = Test-RecoveryNetworkConnectivity `
        -Target $ConnectivityTarget -Count 1
    $time = $null
    if ($after.IsUsable -and $dns.Succeeded -and $connectivity.Reachable) {
        $time = Initialize-RecoveryTime -Configuration @{
            Time = @{ NetworkSynchronizationEnabled = $true }
        } -Force
    }
    return [pscustomobject][ordered]@{
        CompletedAtUtc = Get-RecoveryUtcNow
        DriverLoadStatus = [string]$DriverLoadResult.Status
        BeforeInventory = $before
        HardwareCandidates = $hardware
        PnpRediscovery = $pnp
        NetworkInitialization = $initialization
        DhcpRenewal = $dhcp
        AfterInventory = $after
        DnsTest = $dns
        ConnectivityTest = $connectivity
        Time = $time
        TimestampConfidenceUpgraded = $null -ne $time -and
            [bool]$time.TimestampsTrusted
    }
}


function Initialize-RecoveryNetworking {
    <#
    .SYNOPSIS
    Performs the initial read-only network inventory.
    #>
    [CmdletBinding()]
    param()

    return Get-RecoveryNetworkInventory
}


Export-ModuleMember -Function @(
    'Get-RecoveryNetworkHardwareCandidate'
    'Get-RecoveryIPConfiguration'
    'Get-RecoveryNetworkAdapter'
    'Get-RecoveryNetworkInventory'
    'Initialize-RecoveryNetworking'
    'Invoke-RecoveryNicRecovery'
    'Test-RecoveryNetworkConnectivity'
)
