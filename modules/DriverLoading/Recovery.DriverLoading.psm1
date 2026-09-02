#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'


function Get-RecoveryDriverProperty {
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


function Get-RecoveryDriverProvider {
    [CmdletBinding()]
    param()

    if (Get-Command -Name 'Get-CimInstance' -ErrorAction SilentlyContinue) {
        return 'CIM'
    }

    if (Get-Command -Name 'Get-WmiObject' -ErrorAction SilentlyContinue) {
        return 'WMI'
    }

    return $null
}


function Invoke-RecoveryDriverQuery {
    [CmdletBinding()]
    param()

    $getCimInstance = Get-Command `
        -Name 'Get-CimInstance' `
        -ErrorAction SilentlyContinue
    if ($getCimInstance) {
        & $getCimInstance `
            -ClassName 'Win32_PnPSignedDriver' `
            -ErrorAction Stop
        return
    }

    $getWmiObject = Get-Command `
        -Name 'Get-WmiObject' `
        -ErrorAction SilentlyContinue
    if ($getWmiObject) {
        & $getWmiObject `
            -Class 'Win32_PnPSignedDriver' `
            -ErrorAction Stop
    }
}


function Get-RecoveryDriver {
    <#
    .SYNOPSIS
    Returns a normalized read-only inventory of installed signed drivers.

    .DESCRIPTION
    Queries the active runtime with CIM or WMI. It does not stage, install,
    remove, or load any driver package.
    #>
    [CmdletBinding()]
    param()

    foreach ($driver in @(Invoke-RecoveryDriverQuery)) {
        [pscustomobject]@{
            DeviceName       = Get-RecoveryDriverProperty -InputObject $driver -Name 'DeviceName'
            DeviceClass      = Get-RecoveryDriverProperty -InputObject $driver -Name 'DeviceClass'
            DeviceId         = Get-RecoveryDriverProperty -InputObject $driver -Name 'DeviceID'
            Manufacturer     = Get-RecoveryDriverProperty -InputObject $driver -Name 'Manufacturer'
            DriverProvider   = Get-RecoveryDriverProperty -InputObject $driver -Name 'DriverProviderName'
            DriverVersion    = Get-RecoveryDriverProperty -InputObject $driver -Name 'DriverVersion'
            DriverDate       = Get-RecoveryDriverProperty -InputObject $driver -Name 'DriverDate'
            InfName          = Get-RecoveryDriverProperty -InputObject $driver -Name 'InfName'
            IsSigned         = Get-RecoveryDriverProperty -InputObject $driver -Name 'IsSigned'
            Signer           = Get-RecoveryDriverProperty -InputObject $driver -Name 'Signer'
            Started          = Get-RecoveryDriverProperty -InputObject $driver -Name 'Started'
            Status           = Get-RecoveryDriverProperty -InputObject $driver -Name 'Status'
        }
    }
}


function Get-RecoveryDriverInventory {
    <#
    .SYNOPSIS
    Returns a point-in-time read-only installed-driver inventory.
    #>
    [CmdletBinding()]
    param()

    return [pscustomobject]@{
        DetectedAtUtc = [DateTime]::UtcNow
        Provider      = Get-RecoveryDriverProvider
        Drivers       = @(Get-RecoveryDriver)
    }
}


function Initialize-RecoveryDriverLoading {
    <#
    .SYNOPSIS
    Performs the initial read-only installed-driver inventory.
    #>
    [CmdletBinding()]
    param()

    return Get-RecoveryDriverInventory
}


Export-ModuleMember -Function @(
    'Get-RecoveryDriver'
    'Get-RecoveryDriverInventory'
    'Initialize-RecoveryDriverLoading'
)
