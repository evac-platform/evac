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
}
