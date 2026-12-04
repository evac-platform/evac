#Requires -Version 5.1
Describe 'Scout Wi-Fi launcher' {
    BeforeAll {
        $root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
        $launcher = Join-Path $root 'launcher/Connect-ScoutWifi.ps1'
        Import-Module (Join-Path $root 'src/Wlan/Prime.Wlan.psd1')
        Import-Module (Join-Path $root 'src/Networking/Prime.Networking.psd1')
    }
    BeforeEach {
        Mock Test-Path { $true } -ParameterFilter { $LiteralPath -eq 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT' }
        Mock Install-PrimeWlanStack { [pscustomobject]@{State='Installed';Warnings=@()} }
        Mock Invoke-PrimeWifiDiscovery { [pscustomobject]@{Available=$true;CapabilityReason='WlanCommandsAvailable';Networks=@('Lab Test');Error=$null} }
        Mock Invoke-PrimeWifiAssociation { [pscustomobject]@{Succeeded=$true;Detail='Request accepted'} }
    }
    It 'lists networks without trying to connect' {
        (& $launcher -List).Networks | Should -Contain 'Lab Test'
        Should -Invoke Invoke-PrimeWifiAssociation -Times 0 -Exactly
    }
    It 'returns a submitted request, not a claim of connection' {
        $result = & $launcher -Ssid 'Lab Test' -OpenNetwork
        $result.RequestAccepted | Should -BeTrue
        $result.VerifyWith | Should -Be 'netsh wlan show interfaces'
        Should -Invoke Invoke-PrimeWifiAssociation -Times 1 -Exactly -ParameterFilter { $Ssid -eq 'Lab Test' -and $null -eq $Passphrase }
    }
    It 'stops before association when Scout cannot see an adapter' {
        Mock Invoke-PrimeWifiDiscovery { [pscustomobject]@{Available=$false;CapabilityReason='NoWirelessAdapterDetected';Error=$null} }
        { & $launcher -Ssid 'Lab Test' -OpenNetwork } | Should -Throw '*NoWirelessAdapterDetected*'
        Should -Invoke Invoke-PrimeWifiAssociation -Times 0 -Exactly
    }
    It 'rejects non-WinPE before initializing the network' {
        Mock Test-Path { $false } -ParameterFilter { $LiteralPath -eq 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT' }
        { & $launcher -List } | Should -Throw '*EVAC Scout WinPE*'
        Should -Invoke Install-PrimeWlanStack -Times 0 -Exactly
    }
}
