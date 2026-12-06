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
    It 'selects a network by number and prompts securely for the WPA2 password' {
        Mock Invoke-PrimeWifiDiscovery { [pscustomobject]@{Available=$true;CapabilityReason='WlanCommandsAvailable';Networks=@('First','Lab Test');Error=$null} }
        Mock Read-Host {
            if ($AsSecureString) { return (ConvertTo-SecureString 'fixture-only' -AsPlainText -Force) }
            if ($Prompt -like 'Network number*') { return '2' }
            return ''
        }
        Mock Write-Host {}
        $result = & $launcher -Interactive
        $result.Ssid | Should -Be 'Lab Test'
        Should -Invoke Invoke-PrimeWifiAssociation -Times 1 -Exactly -ParameterFilter {
            $Ssid -eq 'Lab Test' -and $Passphrase -is [Security.SecureString]
        }
    }
    It 'cancels without attempting association' {
        Mock Read-Host { '' }
        Mock Write-Host {}
        (& $launcher -Interactive) | Should -BeNullOrEmpty
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq 'Searching for Wi-Fi networks...' }
        Should -Invoke Invoke-PrimeWifiAssociation -Times 0 -Exactly
    }
    It 'starts native WinRE WLAN without an optional bundle' -Skip:($env:OS -ne 'Windows_NT') {
        Mock Install-PrimeWlanStack { [pscustomobject]@{State='NotIncluded';Warnings=@()} }
        Mock Get-Service {
            $service = [pscustomobject]@{Status='Stopped'}
            $service | Add-Member -MemberType ScriptMethod -Name Start -Value { $this.Status = 'Running' }
            $service | Add-Member -MemberType ScriptMethod -Name WaitForStatus -Value {
                param($status,$timeout); if($this.Status -ne $status) { throw 'Service not started' }
            }
            return $service
        } -ParameterFilter { $Name -eq 'WlanSvc' }
        (& $launcher -List).BundleState | Should -Be 'Native'
        Should -Invoke Get-Service -Times 1 -Exactly -ParameterFilter { $Name -eq 'WlanSvc' }
    }
    It 'rejects non-WinPE before initializing the network' {
        Mock Test-Path { $false } -ParameterFilter { $LiteralPath -eq 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT' }
        { & $launcher -List } | Should -Throw '*EVAC Scout WinPE*'
        Should -Invoke Install-PrimeWlanStack -Times 0 -Exactly
    }
}
