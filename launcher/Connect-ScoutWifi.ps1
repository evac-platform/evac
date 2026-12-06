#Requires -Version 5.1
[CmdletBinding(DefaultParameterSetName='Connect')]
param(
    [Parameter(ParameterSetName='List',Mandatory)][switch]$List,
    [Parameter(ParameterSetName='Interactive',Mandatory)][switch]$Interactive,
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
if ($Interactive) { Write-Host 'Searching for Wi-Fi networks...' }
$wlan = Install-PrimeWlanStack -PlatformContext $context
if ($wlan.State -eq 'NotIncluded') {
    $service = Get-Service -Name 'WlanSvc' -ErrorAction SilentlyContinue
    if ($null -ne $service) {
        if ($service.Status -ne 'Running') {
            $service.Start()
            $service.WaitForStatus('Running', [TimeSpan]::FromSeconds(10))
        }
        $wlan.State = 'Native'
    }
}
$scan = Invoke-PrimeWifiDiscovery
if (-not $scan.Available -and $wlan.State -eq 'Native') {
    $nativeScan = Get-PrimeWifiNetwork
    if ($nativeScan.Available) {
        $scan = [pscustomobject]@{Available=$true;CapabilityReason='NativeWlan';Networks=$nativeScan.Networks;Error=$null}
    }
}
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
if ($Interactive) {
    $networks = @($scan.Networks | Where-Object {
        $_ -and $_ -notmatch '[\x00-\x1F\x7F]' -and [Text.Encoding]::UTF8.GetByteCount($_) -le 32
    })
    if ($networks.Count -eq 0) {
        throw 'No networks found. Run Automatic Driver Recovery if the adapter is missing, then try again.'
    }
    for ($i=0; $i -lt $networks.Count; $i++) { Write-Host ('{0}. {1}' -f ($i+1),$networks[$i]) }
    $choice = Read-Host 'Network number (Enter cancels)'
    if ([string]::IsNullOrWhiteSpace($choice)) { return }
    [int]$selection = 0
    if (-not [int]::TryParse($choice,[ref]$selection) -or $selection -lt 1 -or $selection -gt $networks.Count) {
        throw 'Choose one of the listed network numbers.'
    }
    $Ssid = $networks[$selection-1]
    $security = Read-Host 'Security: Enter = WPA2-Personal, O = open, Q = cancel'
    if ($security -eq 'q') { return }
    if ($security -eq 'o') { $OpenNetwork = $true }
    elseif (-not [string]::IsNullOrWhiteSpace($security)) { throw 'Choose WPA2-Personal or open.' }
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
