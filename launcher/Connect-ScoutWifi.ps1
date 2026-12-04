#Requires -Version 5.1
[CmdletBinding(DefaultParameterSetName='Connect')]
param(
    [Parameter(ParameterSetName='List',Mandatory)][switch]$List,
    [Parameter(ParameterSetName='Connect',Mandatory)][ValidateNotNullOrEmpty()][string]$Ssid,
    [Parameter(ParameterSetName='Connect')][Security.SecureString]$Passphrase,
    [Parameter(ParameterSetName='Connect')][switch]$OpenNetwork
)
$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT')) {
    throw 'Run this command from the EVAC Scout WinPE session.'
}
if ($OpenNetwork -and $PSBoundParameters.ContainsKey('Passphrase')) {
    throw 'Choose either -Passphrase or -OpenNetwork, not both.'
}
if ($PSBoundParameters.ContainsKey('Ssid') -and
    ([string]::IsNullOrWhiteSpace($Ssid) -or [Text.Encoding]::UTF8.GetByteCount($Ssid) -gt 32 -or
     $Ssid -match '[\x00-\x1F\x7F]')) {
    throw 'Enter a valid SSID (1 to 32 UTF-8 bytes, without control characters).'
}

$root = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'src/Wlan/Prime.Wlan.psd1') -ErrorAction Stop
Import-Module (Join-Path $root 'src/Networking/Prime.Networking.psd1') -ErrorAction Stop
$context = [pscustomobject]@{
    PlatformRoot = $root
    Environment = [pscustomobject]@{ IsWinPE = $true }
}
$wlan = Install-PrimeWlanStack -PlatformContext $context
$scan = Invoke-PrimeWifiDiscovery
if ($List) {
    [pscustomobject]@{
        BundleState = $wlan.State
        Available = $scan.Available
        Capability = $scan.CapabilityReason
        Networks = @($scan.Networks)
        ScanError = $scan.Error
        Warnings = @($wlan.Warnings)
    }
    return
}
if (-not $scan.Available) {
    throw ('Wi-Fi unavailable: {0}; bundle: {1}. {2}' -f $scan.CapabilityReason,$wlan.State,$scan.Error)
}
if (-not $OpenNetwork) {
    if (-not $PSBoundParameters.ContainsKey('Passphrase')) {
        $Passphrase = Read-Host 'WPA2-Personal passphrase' -AsSecureString
    }
    if ($null -eq $Passphrase -or $Passphrase.Length -lt 8 -or $Passphrase.Length -gt 63) {
        throw 'A WPA2-Personal passphrase must contain 8 to 63 characters. Use -OpenNetwork only for an open network.'
    }
}
$result = Invoke-PrimeWifiAssociation -Ssid $Ssid -Passphrase $Passphrase
if (-not $result.Succeeded) {
    throw ('Wi-Fi connection request failed: {0}' -f $result.Detail)
}
[pscustomobject]@{
    Ssid = $Ssid
    RequestAccepted = $true
    Detail = $result.Detail
    VerifyWith = 'netsh wlan show interfaces'
}
