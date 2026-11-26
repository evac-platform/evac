#Requires -Version 5.1
Describe 'Recovery boot default timezone' {
    BeforeAll {
        $root=Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Core/Time/Prime.Time.psd1') -Force
        $script:config=Import-PowerShellDataFile (Join-Path $root 'launcher/config.psd1')
    }
    BeforeEach {
        InModuleScope Prime.Time {
            $script:PrimeTimeState=$null
            $script:snapshot=Get-PrimeSystemClockSnapshot
            $script:snapshot.TimeZoneId='UTC'
            Mock Get-PrimeSystemClockSnapshot { $script:snapshot }
            Mock Test-PrimeTimeNetworkAvailable { $true }
            Mock Invoke-PrimeTimeSynchronization {
                [pscustomobject]@{Attempted=$true;Succeeded=$true;Mechanism='SntpUdp';Detail='validated';CorrectionAttempted=$false;CorrectionSucceeded=$false}
            }
            Mock Resolve-PrimeOfflineWindowsTimeZoneContext {
                [pscustomobject]@{State='NoInstallationDetected';TimeZoneId=$null;WindowsRoot=$null;Detail='none'}
            }
            Mock Set-PrimeRuntimeTimeZone { [pscustomobject]@{Applied=$true;Mechanism='Mock'} }
            Mock Invoke-PrimeTimeZoneLookupRequest { throw 'lookup service unreachable' }
            Mock Set-PrimeSystemClockUtc { throw 'Timezone selection must not set UTC.' }
        }
    }
    It 'defaults to Eastern when no offline Windows zone is known' {
        InModuleScope Prime.Time -Parameters @{Config=$script:config} {
            param($Config)
            $result=Initialize-PrimeTime -Configuration $Config -Force
            $result.SynchronizationSucceeded | Should -BeTrue
            Should -Invoke Set-PrimeRuntimeTimeZone -Times 1 -ParameterFilter {$TimeZoneId -eq 'Eastern Standard Time'}
            Should -Invoke Set-PrimeSystemClockUtc -Times 0
        }
    }
    It 'uses a detected Windows zone as the correction even after network UTC succeeds' {
        InModuleScope Prime.Time -Parameters @{Config=$script:config} {
            param($Config)
            Mock Resolve-PrimeOfflineWindowsTimeZoneContext {
                [pscustomobject]@{State='Detected';TimeZoneId='Pacific Standard Time';WindowsRoot='W:\Windows';Detail='detected'}
            }
            $result=Initialize-PrimeTime -Configuration $Config -Force
            $result.TimestampsTrusted | Should -BeTrue
            $result.OfflineWindowsTimeZoneState | Should -Be 'LocallyAuthoritative'
            Should -Invoke Set-PrimeRuntimeTimeZone -Times 1 -ParameterFilter {$TimeZoneId -eq 'Pacific Standard Time'}
            Should -Invoke Set-PrimeSystemClockUtc -Times 0
        }
    }
    It 'keeps Eastern as the default when multiple Windows installations are ambiguous' {
        InModuleScope Prime.Time -Parameters @{Config=$script:config} {
            param($Config)
            Mock Resolve-PrimeOfflineWindowsTimeZoneContext {
                [pscustomobject]@{State='AmbiguousInstallations';TimeZoneId=$null;WindowsRoot=$null;Detail='multiple'}
            }
            [void](Initialize-PrimeTime -Configuration $Config -Force)
            Should -Invoke Set-PrimeRuntimeTimeZone -Times 1 -ParameterFilter {$TimeZoneId -eq 'Eastern Standard Time'}
        }
    }
    It 'does not reapply Eastern when it is already active' {
        InModuleScope Prime.Time -Parameters @{Config=$script:config} {
            param($Config)
            $script:snapshot.TimeZoneId='Eastern Standard Time'
            [void](Initialize-PrimeTime -Configuration $Config -Force)
            Should -Invoke Set-PrimeRuntimeTimeZone -Times 0
        }
    }
    It 'reports timezone application failure and continues initialization' {
        InModuleScope Prime.Time -Parameters @{Config=$script:config} {
            param($Config)
            Mock Set-PrimeRuntimeTimeZone { throw 'zone utility unavailable' }
            $result=Initialize-PrimeTime -Configuration $Config -Force
            $result.Initialized | Should -BeTrue
            $result.Warnings -join ' ' | Should -Match 'zone utility unavailable'
        }
    }

    It 'uses the network-reported zone when no Windows installation exists' {
        InModuleScope Prime.Time -Parameters @{Config=$script:config} {
            param($Config)
            Mock Invoke-PrimeTimeZoneLookupRequest {
                '{"success": true, "timezone": {"id": "America/Chicago", "utc": "-05:00"}}'
            }
            $result=Initialize-PrimeTime -Configuration $Config -Force
            Should -Invoke Set-PrimeRuntimeTimeZone -Times 1 -ParameterFilter {$TimeZoneId -eq 'Central Standard Time'}
            $result.TimeZoneSource | Should -Be 'NetworkLocation'
            $result.NetworkTimeZoneIanaId | Should -Be 'America/Chicago'
            $result.NetworkTimeZoneSource | Should -Be 'ipwho.is'
            Should -Invoke Set-PrimeSystemClockUtc -Times 0
        }
    }
    It 'falls back to the second endpoint and accepts a plain-text zone' {
        InModuleScope Prime.Time -Parameters @{Config=$script:config} {
            param($Config)
            Mock Invoke-PrimeTimeZoneLookupRequest {
                if ($Uri -match 'ipwho') { throw 'timed out' }
                "America/Denver`n"
            }
            [void](Initialize-PrimeTime -Configuration $Config -Force)
            Should -Invoke Set-PrimeRuntimeTimeZone -Times 1 -ParameterFilter {$TimeZoneId -eq 'Mountain Standard Time'}
        }
    }
    It 'never asks the network when one offline Windows installation supplies the zone' {
        InModuleScope Prime.Time -Parameters @{Config=$script:config} {
            param($Config)
            Mock Resolve-PrimeOfflineWindowsTimeZoneContext {
                [pscustomobject]@{State='Detected';TimeZoneId='Pacific Standard Time';WindowsRoot='W:\Windows';Detail='detected'}
            }
            $result=Initialize-PrimeTime -Configuration $Config -Force
            Should -Invoke Invoke-PrimeTimeZoneLookupRequest -Times 0
            Should -Invoke Set-PrimeRuntimeTimeZone -Times 1 -ParameterFilter {$TimeZoneId -eq 'Pacific Standard Time'}
            $result.TimeZoneSource | Should -Be 'OfflineWindows'
        }
    }
    It 'keeps Eastern when the lookup is unavailable, unmapped, malformed or disabled' {
        InModuleScope Prime.Time -Parameters @{Config=$script:config} {
            param($Config)
            Mock Invoke-PrimeTimeZoneLookupRequest { 'Antarctica/Troll' }
            [void](Initialize-PrimeTime -Configuration $Config -Force)
            Mock Invoke-PrimeTimeZoneLookupRequest { '<html>blocked</html>' }
            [void](Initialize-PrimeTime -Configuration $Config -Force)
            Mock Invoke-PrimeTimeZoneLookupRequest { throw 'offline' }
            [void](Initialize-PrimeTime -Configuration $Config -Force)
            $disabled = @{} + $Config
            $disabled.Time = @{} + $Config.Time
            $disabled.Time.NetworkTimeZoneLookupEnabled = $false
            Mock Invoke-PrimeTimeZoneLookupRequest { 'America/Chicago' }
            $result = Initialize-PrimeTime -Configuration $disabled -Force
            Should -Invoke Set-PrimeRuntimeTimeZone -Times 4 -ParameterFilter {$TimeZoneId -eq 'Eastern Standard Time'}
            $result.TimeZoneSource | Should -Be 'ConfiguredDefault'
            $result.NetworkTimeZoneState | Should -Be 'Disabled'
        }
    }
    It 'does not look up the zone when no network is available' {
        InModuleScope Prime.Time -Parameters @{Config=$script:config} {
            param($Config)
            Mock Test-PrimeTimeNetworkAvailable { $false }
            [void](Initialize-PrimeTime -Configuration $Config -Force)
            Should -Invoke Invoke-PrimeTimeZoneLookupRequest -Times 0
            Should -Invoke Set-PrimeRuntimeTimeZone -Times 1 -ParameterFilter {$TimeZoneId -eq 'Eastern Standard Time'}
        }
    }
    It 'maps IANA zones to Windows zones and rejects unknown ones' {
        InModuleScope Prime.Time {
            ConvertTo-PrimeWindowsTimeZoneId 'America/New_York' | Should -Be 'Eastern Standard Time'
            ConvertTo-PrimeWindowsTimeZoneId 'america/los_angeles' | Should -Be 'Pacific Standard Time'
            ConvertTo-PrimeWindowsTimeZoneId 'Nowhere/Invented' | Should -BeNullOrEmpty
            ConvertTo-PrimeWindowsTimeZoneId '' | Should -BeNullOrEmpty
        }
    }
}
