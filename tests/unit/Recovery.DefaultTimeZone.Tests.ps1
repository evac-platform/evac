#Requires -Version 5.1
Describe 'Recovery boot default timezone' {
    BeforeAll {
        $root=Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Core/Time/Recovery.Time.psd1') -Force
        $script:config=Import-PowerShellDataFile (Join-Path $root 'launcher/config.psd1')
    }
    BeforeEach {
        InModuleScope Recovery.Time {
            $script:RecoveryTimeState=$null
            $script:snapshot=Get-RecoverySystemClockSnapshot
            $script:snapshot.TimeZoneId='UTC'
            Mock Get-RecoverySystemClockSnapshot { $script:snapshot }
            Mock Test-RecoveryTimeNetworkAvailable { $true }
            Mock Invoke-RecoveryTimeSynchronization {
                [pscustomobject]@{Attempted=$true;Succeeded=$true;Mechanism='SntpUdp';Detail='validated';CorrectionAttempted=$false;CorrectionSucceeded=$false}
            }
            Mock Resolve-RecoveryOfflineWindowsTimeZoneContext {
                [pscustomobject]@{State='NoInstallationDetected';TimeZoneId=$null;WindowsRoot=$null;Detail='none'}
            }
            Mock Set-RecoveryRuntimeTimeZone { [pscustomobject]@{Applied=$true;Mechanism='Mock'} }
            Mock Invoke-RecoveryTimeZoneLookupRequest { throw 'lookup service unreachable' }
            Mock Set-RecoverySystemClockUtc { throw 'Timezone selection must not set UTC.' }
        }
    }
    It 'defaults to Eastern when no offline Windows zone is known' {
        InModuleScope Recovery.Time -Parameters @{Config=$script:config} {
            param($Config)
            $result=Initialize-RecoveryTime -Configuration $Config -Force
            $result.SynchronizationSucceeded | Should -BeTrue
            Should -Invoke Set-RecoveryRuntimeTimeZone -Times 1 -ParameterFilter {$TimeZoneId -eq 'Eastern Standard Time'}
            Should -Invoke Set-RecoverySystemClockUtc -Times 0
        }
    }
    It 'uses a detected Windows zone as the correction even after network UTC succeeds' {
        InModuleScope Recovery.Time -Parameters @{Config=$script:config} {
            param($Config)
            Mock Resolve-RecoveryOfflineWindowsTimeZoneContext {
                [pscustomobject]@{State='Detected';TimeZoneId='Pacific Standard Time';WindowsRoot='W:\Windows';Detail='detected'}
            }
            $result=Initialize-RecoveryTime -Configuration $Config -Force
            $result.TimestampsTrusted | Should -BeTrue
            $result.OfflineWindowsTimeZoneState | Should -Be 'LocallyAuthoritative'
            Should -Invoke Set-RecoveryRuntimeTimeZone -Times 1 -ParameterFilter {$TimeZoneId -eq 'Pacific Standard Time'}
            Should -Invoke Set-RecoverySystemClockUtc -Times 0
        }
    }
    It 'keeps Eastern as the default when multiple Windows installations are ambiguous' {
        InModuleScope Recovery.Time -Parameters @{Config=$script:config} {
            param($Config)
            Mock Resolve-RecoveryOfflineWindowsTimeZoneContext {
                [pscustomobject]@{State='AmbiguousInstallations';TimeZoneId=$null;WindowsRoot=$null;Detail='multiple'}
            }
            [void](Initialize-RecoveryTime -Configuration $Config -Force)
            Should -Invoke Set-RecoveryRuntimeTimeZone -Times 1 -ParameterFilter {$TimeZoneId -eq 'Eastern Standard Time'}
        }
    }
    It 'does not reapply Eastern when it is already active' {
        InModuleScope Recovery.Time -Parameters @{Config=$script:config} {
            param($Config)
            $script:snapshot.TimeZoneId='Eastern Standard Time'
            [void](Initialize-RecoveryTime -Configuration $Config -Force)
            Should -Invoke Set-RecoveryRuntimeTimeZone -Times 0
        }
    }
    It 'reports timezone application failure and continues initialization' {
        InModuleScope Recovery.Time -Parameters @{Config=$script:config} {
            param($Config)
            Mock Set-RecoveryRuntimeTimeZone { throw 'zone utility unavailable' }
            $result=Initialize-RecoveryTime -Configuration $Config -Force
            $result.Initialized | Should -BeTrue
            $result.Warnings -join ' ' | Should -Match 'zone utility unavailable'
        }
    }

    It 'uses the network-reported zone when no Windows installation exists' {
        InModuleScope Recovery.Time -Parameters @{Config=$script:config} {
            param($Config)
            Mock Invoke-RecoveryTimeZoneLookupRequest {
                '{"success": true, "timezone": {"id": "America/Chicago", "utc": "-05:00"}}'
            }
            $result=Initialize-RecoveryTime -Configuration $Config -Force
            Should -Invoke Set-RecoveryRuntimeTimeZone -Times 1 -ParameterFilter {$TimeZoneId -eq 'Central Standard Time'}
            $result.TimeZoneSource | Should -Be 'NetworkLocation'
            $result.NetworkTimeZoneIanaId | Should -Be 'America/Chicago'
            $result.NetworkTimeZoneSource | Should -Be 'ipwho.is'
            Should -Invoke Set-RecoverySystemClockUtc -Times 0
        }
    }
    It 'falls back to the second endpoint and accepts a plain-text zone' {
        InModuleScope Recovery.Time -Parameters @{Config=$script:config} {
            param($Config)
            Mock Invoke-RecoveryTimeZoneLookupRequest {
                if ($Uri -match 'ipwho') { throw 'timed out' }
                "America/Denver`n"
            }
            [void](Initialize-RecoveryTime -Configuration $Config -Force)
            Should -Invoke Set-RecoveryRuntimeTimeZone -Times 1 -ParameterFilter {$TimeZoneId -eq 'Mountain Standard Time'}
        }
    }
    It 'never asks the network when one offline Windows installation supplies the zone' {
        InModuleScope Recovery.Time -Parameters @{Config=$script:config} {
            param($Config)
            Mock Resolve-RecoveryOfflineWindowsTimeZoneContext {
                [pscustomobject]@{State='Detected';TimeZoneId='Pacific Standard Time';WindowsRoot='W:\Windows';Detail='detected'}
            }
            $result=Initialize-RecoveryTime -Configuration $Config -Force
            Should -Invoke Invoke-RecoveryTimeZoneLookupRequest -Times 0
            Should -Invoke Set-RecoveryRuntimeTimeZone -Times 1 -ParameterFilter {$TimeZoneId -eq 'Pacific Standard Time'}
            $result.TimeZoneSource | Should -Be 'OfflineWindows'
        }
    }
    It 'keeps Eastern when the lookup is unavailable, unmapped, malformed or disabled' {
        InModuleScope Recovery.Time -Parameters @{Config=$script:config} {
            param($Config)
            Mock Invoke-RecoveryTimeZoneLookupRequest { 'Antarctica/Troll' }
            [void](Initialize-RecoveryTime -Configuration $Config -Force)
            Mock Invoke-RecoveryTimeZoneLookupRequest { '<html>blocked</html>' }
            [void](Initialize-RecoveryTime -Configuration $Config -Force)
            Mock Invoke-RecoveryTimeZoneLookupRequest { throw 'offline' }
            [void](Initialize-RecoveryTime -Configuration $Config -Force)
            $disabled = @{} + $Config
            $disabled.Time = @{} + $Config.Time
            $disabled.Time.NetworkTimeZoneLookupEnabled = $false
            Mock Invoke-RecoveryTimeZoneLookupRequest { 'America/Chicago' }
            $result = Initialize-RecoveryTime -Configuration $disabled -Force
            Should -Invoke Set-RecoveryRuntimeTimeZone -Times 4 -ParameterFilter {$TimeZoneId -eq 'Eastern Standard Time'}
            $result.TimeZoneSource | Should -Be 'ConfiguredDefault'
            $result.NetworkTimeZoneState | Should -Be 'Disabled'
        }
    }
    It 'does not look up the zone when no network is available' {
        InModuleScope Recovery.Time -Parameters @{Config=$script:config} {
            param($Config)
            Mock Test-RecoveryTimeNetworkAvailable { $false }
            [void](Initialize-RecoveryTime -Configuration $Config -Force)
            Should -Invoke Invoke-RecoveryTimeZoneLookupRequest -Times 0
            Should -Invoke Set-RecoveryRuntimeTimeZone -Times 1 -ParameterFilter {$TimeZoneId -eq 'Eastern Standard Time'}
        }
    }
    It 'maps IANA zones to Windows zones and rejects unknown ones' {
        InModuleScope Recovery.Time {
            ConvertTo-RecoveryWindowsTimeZoneId 'America/New_York' | Should -Be 'Eastern Standard Time'
            ConvertTo-RecoveryWindowsTimeZoneId 'america/los_angeles' | Should -Be 'Pacific Standard Time'
            ConvertTo-RecoveryWindowsTimeZoneId 'Nowhere/Invented' | Should -BeNullOrEmpty
            ConvertTo-RecoveryWindowsTimeZoneId '' | Should -BeNullOrEmpty
        }
    }
}
