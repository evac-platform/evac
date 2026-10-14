#Requires -Version 5.1
Describe 'Automatic boot time synchronization' {
    BeforeAll {
        $root=Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Core/Time/Recovery.Time.psd1') -Force
        $script:bootConfig=Import-PowerShellDataFile (Join-Path $root 'launcher/config.psd1')
    }
    BeforeEach {
        InModuleScope Recovery.Time {
            $script:RecoveryTimeState=$null
            $script:networkChecks=0
            Mock Start-Sleep {}
            Mock Set-RecoveryRuntimeTimeZone { [pscustomobject]@{Applied=$true;Mechanism='Mock'} }
            Mock Resolve-RecoveryOfflineWindowsTimeZoneContext {
                [pscustomobject]@{State='NoInstallationDetected';TimeZoneId=$null;WindowsRoot=$null;Detail='none'}
            }
            Mock Test-RecoveryTimeNetworkAvailable { $true }
            Mock Invoke-RecoveryTimeSynchronization {
                [pscustomobject]@{Attempted=$true;Succeeded=$true;Mechanism='SntpUdp';Detail='validated'}
            }
        }
    }
    It 'uses automatic boot correction without requiring a menu action' {
        InModuleScope Recovery.Time -Parameters @{Config=$script:bootConfig} {
            param($Config)
            $result=Initialize-RecoveryTime -Configuration $Config -Force
            $result.SynchronizationSucceeded | Should -BeTrue
            Should -Invoke Invoke-RecoveryTimeSynchronization -Times 1 -ParameterFilter {$ExplicitNetworkSynchronization}
            Should -Invoke Start-Sleep -Times 0
        }
    }
    It 'continues immediately offline without waiting or setting the clock' {
        InModuleScope Recovery.Time -Parameters @{Config=$script:bootConfig} {
            param($Config)
            Mock Test-RecoveryTimeNetworkAvailable { $false }
            Mock Set-RecoverySystemClockUtc { throw 'must not change clock' }
            $result=Initialize-RecoveryTime -Configuration $Config -Force
            $result.SynchronizationAttempted | Should -BeFalse
            $result.TimestampsTrusted | Should -BeFalse
            Should -Invoke Start-Sleep -Times 0
            Should -Invoke Invoke-RecoveryTimeSynchronization -Times 0
            Should -Invoke Set-RecoverySystemClockUtc -Times 0
        }
    }
    It 'retries a failed lookup once when boot networking is still settling' {
        InModuleScope Recovery.Time -Parameters @{Config=$script:bootConfig} {
            param($Config)
            $script:syncAttempts=0
            Mock Invoke-RecoveryTimeSynchronization {
                $script:syncAttempts++
                [pscustomobject]@{Attempted=$true;Succeeded=($script:syncAttempts -eq 2);Mechanism='SntpUdp';Detail='test'}
            }
            $result=Initialize-RecoveryTime -Configuration $Config -Force
            $result.SynchronizationSucceeded | Should -BeTrue
            Should -Invoke Invoke-RecoveryTimeSynchronization -Times 2
            Should -Invoke Start-Sleep -Times 1
        }
    }
    It 'stops retrying and keeps timestamps untrusted when the network time service is unreachable' {
        InModuleScope Recovery.Time -Parameters @{Config=$script:bootConfig} {
            param($Config)
            Mock Set-RecoverySystemClockUtc { throw 'must not change clock' }
            Mock Invoke-RecoveryTimeSynchronization {
                [pscustomobject]@{Attempted=$true;Succeeded=$false;Mechanism='SntpUdp';Detail='UDP timeout'}
            }
            $result=Initialize-RecoveryTime -Configuration $Config -Force
            $result.SynchronizationSucceeded | Should -BeFalse
            $result.TimestampsTrusted | Should -BeFalse
            Should -Invoke Invoke-RecoveryTimeSynchronization -Times 2
            Should -Invoke Set-RecoverySystemClockUtc -Times 0
        }
    }
    It 'honors disabled automatic synchronization without waiting or querying servers' {
        InModuleScope Recovery.Time {
            $result=Initialize-RecoveryTime -Configuration @{Time=@{
                NetworkSynchronizationEnabled=$false
                AllowLargeAutomaticClockCorrection=$true
            }} -Force
            $result.SynchronizationAttempted | Should -BeFalse
            Should -Invoke Start-Sleep -Times 0
            Should -Invoke Invoke-RecoveryTimeSynchronization -Times 0
        }
    }
}
