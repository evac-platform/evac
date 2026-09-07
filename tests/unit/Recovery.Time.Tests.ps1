#Requires -Version 5.1

Describe 'Recovery.Time' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path $root 'src/Core/Time/Recovery.Time.psm1'
    }

    BeforeEach {
        Remove-Module Recovery.Time -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
    }

    AfterEach { Remove-Module Recovery.Time -ErrorAction SilentlyContinue }

    It 'records correct UTC/local conversion and DST state from one snapshot' {
        InModuleScope Recovery.Time {
            Mock Get-RecoverySystemClockSnapshot {
                [pscustomobject]@{
                    LocalTime=[DateTime]'2026-07-01T08:00:00'
                    UtcTime=[DateTime]'2026-07-01T12:00:00Z'
                    TimeZoneId='Eastern Standard Time'; UtcOffsetMinutes=-240
                    DaylightSavingActive=$true
                }
            }
            Mock Test-RecoveryTimeNetworkAvailable { $false }
            $result = Initialize-RecoveryTime
            $result.UtcOffsetMinutes | Should -Be -240
            $result.DaylightSavingActive | Should -BeTrue
            $result.PostCorrectionUtcTime | Should -Be ([DateTime]'2026-07-01T12:00:00Z')
        }
    }

    It 'marks no-network and no-offline-Windows time as untrusted without blocking' {
        InModuleScope Recovery.Time {
            Mock Test-RecoveryTimeNetworkAvailable { $false }
            Mock Get-RecoveryOfflineWindowsCandidates { @() }
            $result = Initialize-RecoveryTime
            $result.SynchronizationAttempted | Should -BeFalse
            $result.SynchronizationSucceeded | Should -BeFalse
            $result.OfflineWindowsTimeZoneState | Should -Be 'NoInstallationDetected'
            $result.Warnings -join ' ' | Should -Match 'could not be validated'
        }
    }

    It 'applies timezone context discovered read-only from one offline Windows installation' {
        InModuleScope Recovery.Time {
            Mock Test-RecoveryTimeNetworkAvailable { $false }
            Mock Get-RecoveryOfflineWindowsCandidates {
                [pscustomobject]@{
                    WindowsRoot = 'C:\Windows'
                    SystemHivePath = 'C:\Windows\System32\config\SYSTEM'
                }
            }
            Mock Read-RecoveryOfflineWindowsTimeZoneId { 'Eastern Standard Time' }
            Mock Set-RecoveryRuntimeTimeZone {}

            $result = Initialize-RecoveryTime

            $result.OfflineWindowsTimeZoneState | Should -Be 'Applied'
            $result.OfflineWindowsTimeZoneId | Should -Be 'Eastern Standard Time'
            $result.OfflineWindowsRoot | Should -Be 'C:\Windows'
            $result.TimeSourceConfidence | Should -Be 'TimezoneContextOnly'
            Should -Invoke Read-RecoveryOfflineWindowsTimeZoneId -Times 1
        }
    }

    It 'uses Set-TimeZone when WinPE does not contain tzutil' {
        InModuleScope Recovery.Time {
            Mock Get-Command {
                if ($Name -eq 'Set-TimeZone') { return 'Set-TimeZone' }
                return $null
            }
            Mock Set-TimeZone {}

            Set-RecoveryRuntimeTimeZone -TimeZoneId 'Eastern Standard Time'

            Should -Invoke Set-TimeZone -Times 1 -ParameterFilter {
                $Id -eq 'Eastern Standard Time'
            }
        }
    }

    It 'uses authoritative network time when supported synchronization succeeds' {
        InModuleScope Recovery.Time {
            Mock Test-RecoveryTimeNetworkAvailable { $true }
            Mock Invoke-RecoveryTimeSynchronization {
                [pscustomobject]@{ Attempted=$true; Succeeded=$true; Mechanism='TestNtp'; Detail='ok' }
            }
            $result = Initialize-RecoveryTime
            $result.TimeSource | Should -Be 'AuthoritativeNetworkTime'
            $result.TimeSourceConfidence | Should -Be 'Authoritative'
            $result.TimestampsTrusted | Should -BeTrue
        }
    }

    It 'records time-sync failure and continues with untrusted timestamps' {
        InModuleScope Recovery.Time {
            Mock Test-RecoveryTimeNetworkAvailable { $true }
            Mock Invoke-RecoveryTimeSynchronization { throw 'sync failed' }
            $result = Initialize-RecoveryTime
            $result.SynchronizationAttempted | Should -BeTrue
            $result.SynchronizationSucceeded | Should -BeFalse
            $result.SynchronizationDetail | Should -Be 'sync failed'
        }
    }

    It 'rejects malformed offline timezone data without blocking startup' {
        InModuleScope Recovery.Time {
            Mock Test-RecoveryTimeNetworkAvailable { $false }
            Mock Set-RecoveryRuntimeTimeZone { throw 'unknown timezone' }
            $result = Initialize-RecoveryTime -OfflineWindowsTimeZoneId 'bad-zone'
            $result.OfflineWindowsTimeZoneState | Should -Be 'MalformedOrUnsupported'
            $result.Warnings -join ' ' | Should -Match 'unknown timezone'
        }
    }

    It 'marks an implausible clock and remains operational' {
        InModuleScope Recovery.Time {
            Mock Get-RecoverySystemClockSnapshot {
                [pscustomobject]@{
                    LocalTime=[DateTime]'2001-01-01'; UtcTime=[DateTime]'2001-01-01Z'
                    TimeZoneId='UTC'; UtcOffsetMinutes=0; DaylightSavingActive=$false
                }
            }
            Mock Test-RecoveryTimeNetworkAvailable { $false }
            $result = Initialize-RecoveryTime
            $result.ClockPlausible | Should -BeFalse
            $result.Warnings -join ' ' | Should -Match 'implausible'
        }
    }

    It 'is idempotent after successful initialization' {
        InModuleScope Recovery.Time {
            Mock Test-RecoveryTimeNetworkAvailable { $false }
            $first = Initialize-RecoveryTime
            $second = Initialize-RecoveryTime
            $second | Should -Be $first
            Should -Invoke Test-RecoveryTimeNetworkAvailable -Times 1
        }
    }
}
