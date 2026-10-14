#Requires -Version 5.1

Describe 'Recovery.Time' {
    It 'uses a UTC NTP epoch independent of the runtime time zone' {
        InModuleScope Recovery.Time {
            $epoch = Get-RecoveryNtpEpochUtc
            $unixEpoch = [DateTime]::new(1970, 1, 1, 0, 0, 0,
                [DateTimeKind]::Utc)

            $epoch.Kind | Should -Be 'Utc'
            ($unixEpoch - $epoch).TotalSeconds | Should -Be 2208988800
        }
    }

    It 'corrects a four-hour runtime clock offset from validated network UTC' {
        InModuleScope Recovery.Time {
            Mock Get-RecoverySystemClockSnapshot { [pscustomobject]@{
                RuntimeLocalTime=[DateTime]'2026-09-14T14:33:00'
                RuntimeUtcTime=[DateTime]'2026-09-14T18:33:00Z'
                RuntimeDateTimeOffset=[DateTimeOffset]'2026-09-14T14:33:00-04:00'
                TimeZoneId='Eastern Standard Time'
            } }
            Mock Get-RecoveryNetworkTimeReference { [pscustomobject]@{
                ReferenceUtcTime=[DateTime]'2026-09-14T22:33:00Z'
                Delta=[TimeSpan]::FromHours(4)
                SelectedServer='time.example'; Samples=@()
            } }
            Mock Set-RecoverySystemClockUtc {}

            $result=Invoke-RecoveryTimeSynchronization

            $result.Succeeded | Should -BeTrue
            $result.CorrectionAttempted | Should -BeTrue
            $result.CorrectionSucceeded | Should -BeTrue
            Should -Invoke Set-RecoverySystemClockUtc -Times 1 -ParameterFilter {
                $UtcTime -eq [DateTime]'2026-09-14T22:33:00Z'
            }
        }
    }
    It 'requires an explicit network sync action to correct an eleven-day clock error' {
        InModuleScope Recovery.Time {
            Mock Get-RecoverySystemClockSnapshot { [pscustomobject]@{
                RuntimeLocalTime=[DateTime]'2026-09-29T00:00:00'
                RuntimeUtcTime=[DateTime]'2026-09-29T00:00:00Z'
                RuntimeDateTimeOffset=[DateTimeOffset]'2026-09-29T00:00:00Z'
            } }
            Mock Get-RecoveryNetworkTimeReference { [pscustomobject]@{
                ReferenceUtcTime=[DateTime]'2026-10-10T00:00:00Z'
                Delta=[TimeSpan]::FromDays(11); SelectedServer='test'; Samples=@()
            } }
            Mock Set-RecoverySystemClockUtc {}
            $automatic=Invoke-RecoveryTimeSynchronization
            $automatic.Succeeded | Should -BeFalse
            Should -Invoke Set-RecoverySystemClockUtc -Times 0
            $explicit=Invoke-RecoveryTimeSynchronization -ExplicitNetworkSynchronization
            $explicit.Succeeded | Should -BeTrue
            Should -Invoke Set-RecoverySystemClockUtc -Times 1 -ParameterFilter {
                $UtcTime -eq [DateTime]'2026-10-10T00:00:00Z'
            }
        }
    }

    It 'does not set the clock when an explicit network lookup fails' {
        InModuleScope Recovery.Time {
            Mock Get-RecoveryNetworkTimeReference { throw 'UDP timeout' }
            Mock Set-RecoverySystemClockUtc {}
            $result=Invoke-RecoveryTimeSynchronization -ExplicitNetworkSynchronization
            $result.Succeeded | Should -BeFalse
            $result.Detail | Should -Match 'UDP timeout'
            Should -Invoke Set-RecoverySystemClockUtc -Times 0
        }
    }

    It 'automatically corrects an eleven-day clock error with the boot profile policy' {
        InModuleScope Recovery.Time {
            Mock Test-RecoveryTimeNetworkAvailable { $true }
            Mock Resolve-RecoveryOfflineWindowsTimeZoneContext {
                [pscustomobject]@{State='NoInstallationDetected';TimeZoneId=$null;WindowsRoot=$null;Detail='none'}
            }
            Mock Get-RecoveryNetworkTimeReference { [pscustomobject]@{
                ReferenceUtcTime=[DateTime]'2026-10-11T00:00:00Z'
                Delta=[TimeSpan]::FromDays(11);SelectedServer='test';Samples=@()
            } }
            Mock Set-RecoverySystemClockUtc {}
            $result=Initialize-RecoveryTime -Configuration @{Time=@{
                NetworkSynchronizationEnabled=$true;AllowLargeAutomaticClockCorrection=$true
            }} -Force
            $result.SynchronizationSucceeded | Should -BeTrue
            $result.TimestampsTrusted | Should -BeTrue
            Should -Invoke Set-RecoverySystemClockUtc -Times 1 -ParameterFilter {
                $UtcTime -eq [DateTime]'2026-10-11T00:00:00Z'
            }
        }
    }

    It 'attempts an explicitly requested network sync despite unavailable adapter discovery' {
        InModuleScope Recovery.Time {
            Mock Test-RecoveryTimeNetworkAvailable { $false }
            Mock Resolve-RecoveryOfflineWindowsTimeZoneContext { [pscustomobject]@{
                State='NoInstallationDetected';TimeZoneId=$null;WindowsRoot=$null;Detail='none'
            } }
            Mock Invoke-RecoveryTimeSynchronization { [pscustomobject]@{
                Attempted=$true;Succeeded=$false;Mechanism='SntpUdp';Detail='UDP timeout'
            } }
            $automatic=Initialize-RecoveryTime
            Should -Invoke Invoke-RecoveryTimeSynchronization -Times 0
            $explicit=Initialize-RecoveryTime -SynchronizeFromNetwork
            $explicit.SynchronizationAttempted | Should -BeTrue
            $explicit.SynchronizationDetail | Should -Be 'UDP timeout'
            $explicit.TimestampsTrusted | Should -BeFalse
            Should -Invoke Invoke-RecoveryTimeSynchronization -Times 1 -ParameterFilter {
                $ExplicitNetworkSynchronization
            }
        }
    }

    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path $root 'src/Core/Time/Recovery.Time.psm1'
        $script:CreatedSetTimeZoneShim = $false
        if (-not (Get-Command Set-TimeZone -ErrorAction SilentlyContinue)) {
            function global:Set-TimeZone {
                param([string]$Id, $ErrorAction)
                throw 'Cross-platform Set-TimeZone test shim must be mocked.'
            }
            $script:CreatedSetTimeZoneShim = $true
        }
    }

    BeforeEach {
        Remove-Module Recovery.Time -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
    }

    AfterEach { Remove-Module Recovery.Time -ErrorAction SilentlyContinue }
    AfterAll {
        if ($script:CreatedSetTimeZoneShim) {
            Remove-Item Function:\Set-TimeZone -ErrorAction SilentlyContinue
        }
    }

    It 'decodes signed registry biases without changing missing or already signed values' {
        InModuleScope Recovery.Time {
            ConvertFrom-RecoveryTimeBias ([uint32]4294967236) | Should -Be -60
            ConvertFrom-RecoveryTimeBias -60 | Should -Be -60
            ConvertFrom-RecoveryTimeBias 300 | Should -Be 300
            ConvertFrom-RecoveryTimeBias 0 | Should -Be 0
            ConvertFrom-RecoveryTimeBias $null | Should -BeNullOrEmpty
        }
    }

    It 'records Get-Date UTC DateTimeOffset timezone and DST independently' {
        InModuleScope Recovery.Time {
            $result = Get-RecoverySystemClockSnapshot
            $result.RuntimeLocalTime | Should -Not -BeNullOrEmpty
            $result.RuntimeUtcTime | Should -Not -BeNullOrEmpty
            $result.RuntimeDateTimeOffset | Should -BeOfType DateTimeOffset
            $result.GetDateValue | Should -BeOfType DateTime
            $result.DateTimeUtcNow.Kind | Should -Be 'Utc'
            $result.DstState | Should -BeIn @('Active', 'Inactive')
        }
    }

    It 'uses matching offline Windows timezone context as local authority without reapplying it' {
        InModuleScope Recovery.Time {
            Mock Get-RecoverySystemClockSnapshot {
                [pscustomobject]@{
                    RuntimeLocalTime=[DateTime]'2026-07-01T08:00:00'
                    RuntimeUtcTime=[DateTime]'2026-07-01T12:00:00Z'
                    RuntimeDateTimeOffset=[DateTimeOffset]'2026-07-01T08:00:00-04:00'
                    GetDateValue=[DateTime]'2026-07-01T08:00:00'
                    DateTimeUtcNow=[DateTime]'2026-07-01T12:00:00Z'
                    TimeZoneId='Eastern Standard Time'; UtcOffsetMinutes=-240
                    DstState='Active'; DaylightSavingActive=$true
                }
            }
            Mock Get-RecoveryRuntimeRtcContext { [pscustomobject]@{
                    RtcInterpretation='Unknown'; RtcInterpretationState='Unavailable'
                    RealTimeIsUniversal=$null; FirmwareClockValue=$null
                    FirmwareClockState='Unavailable'; Detail='unavailable'
                } }
            Mock Test-RecoveryTimeNetworkAvailable { $false }
            Mock Get-RecoveryOfflineWindowsCandidates { [pscustomobject]@{
                    WindowsRoot='C:\Windows'
                    SystemHivePath='C:\Windows\System32\config\SYSTEM'
                } }
            Mock Read-RecoveryOfflineWindowsTimeContext { [pscustomobject]@{
                    TimeZoneId='Eastern Standard Time'; ExpectedUtcOffsetMinutes=-240
                    DstState='Active'; Bias=300; StandardBias=0; DaylightBias=-60
                    ActiveTimeBias=240; DynamicDaylightTimeDisabled=0
                    RealTimeIsUniversal=$null; RtcInterpretation='LocalTimeDefault'
                } }
            Mock Set-RecoveryRuntimeTimeZone {}
            Mock Set-RecoverySystemClockUtc {}

            $result = Initialize-RecoveryTime

            $result.OfflineWindowsTimeZoneState | Should -Be 'LocallyAuthoritative'
            $result.OfflineWindowsTimeZoneId | Should -Be 'Eastern Standard Time'
            $result.OfflineWindowsExpectedUtcOffsetMinutes | Should -Be -240
            $result.OfflineWindowsDstState | Should -Be 'Active'
            $result.TimeZoneContextApplied | Should -BeFalse
            Should -Invoke Read-RecoveryOfflineWindowsTimeContext -Times 1
            Should -Invoke Set-RecoveryRuntimeTimeZone -Times 0
            Should -Invoke Set-RecoverySystemClockUtc -Times 0
        }
    }

    It 'uses tzutil when it is available' {
        InModuleScope Recovery.Time {
            Mock Get-RecoverySystemClockSnapshot { [pscustomobject]@{
                    RuntimeUtcTime=[DateTime]'2026-01-01T12:00:00Z'
                } }
            Mock Get-Command {
                if ($Name -eq 'tzutil.exe') {
                    return [pscustomobject]@{ Source='X:\Windows\System32\tzutil.exe' }
                }
                return $null
            }
            Mock Invoke-RecoveryTimeZoneUtility { [pscustomobject]@{
                    ExitCode=0; Output=@()
                } }
            Mock Set-TimeZone {}

            $result = Set-RecoveryRuntimeTimeZone `
                -TimeZoneId 'Eastern Standard Time'

            $result.Mechanism | Should -Be 'TimeZoneUtility'
            $result.ClockCorrectionAttempted | Should -BeFalse
            Should -Invoke Invoke-RecoveryTimeZoneUtility -Times 1 `
                -ParameterFilter { $TimeZoneId -eq 'Eastern Standard Time' }
            Should -Invoke Set-TimeZone -Times 0
        }
    }

    It 'uses Set-TimeZone when WinPE does not contain tzutil' {
        InModuleScope Recovery.Time {
            Mock Get-RecoverySystemClockSnapshot { [pscustomobject]@{
                    RuntimeUtcTime=[DateTime]'2026-01-01T12:00:00Z'
                } }
            Mock Get-Command {
                if ($Name -eq 'Set-TimeZone') { return 'Set-TimeZone' }
                return $null
            }
            Mock Set-TimeZone {}

            $result = Set-RecoveryRuntimeTimeZone `
                -TimeZoneId 'Eastern Standard Time'

            $result.Mechanism | Should -Be 'Set-TimeZone'
            Should -Invoke Set-TimeZone -Times 1 -ParameterFilter {
                $Id -eq 'Eastern Standard Time'
            }
        }
    }

    It 'enforces that timezone context alone never authorizes clock correction' {
        InModuleScope Recovery.Time {
            Mock Get-RecoverySystemClockSnapshot { [pscustomobject]@{
                    RuntimeUtcTime=[DateTime]'2026-03-08T07:00:00Z'
                } }
            Mock Get-Command {
                if ($Name -eq 'Set-TimeZone') { return 'Set-TimeZone' }
                return $null
            }
            Mock Set-TimeZone {}
            Mock Set-RecoverySystemClockUtc {}

            $result = Set-RecoveryRuntimeTimeZone `
                -TimeZoneId 'Eastern Standard Time'

            $result.ClockCorrectionAttempted | Should -BeFalse
            $result.ClockCorrectionApplied | Should -BeFalse
            $result.ClockCorrectionDelta | Should -BeNullOrEmpty
            Should -Invoke Set-RecoverySystemClockUtc -Times 0
        }
    }

    It 'uses one offline Windows timezone as local authority without correcting UTC' {
        InModuleScope Recovery.Time {
            $script:snapshot = 0
            Mock Get-RecoverySystemClockSnapshot {
                $script:snapshot++
                $utc = ([DateTime]'2026-03-08T07:00:00Z').AddSeconds(
                    $script:snapshot - 1)
                [pscustomobject]@{
                    RuntimeLocalTime=$utc; RuntimeUtcTime=$utc
                    RuntimeDateTimeOffset=[DateTimeOffset]$utc; GetDateValue=$utc
                    DateTimeUtcNow=$utc; TimeZoneId='UTC'; UtcOffsetMinutes=0
                    DstState='Inactive'; DaylightSavingActive=$false
                }
            }
            Mock Get-RecoveryRuntimeRtcContext { [pscustomobject]@{
                    RtcInterpretation='Unknown'; RtcInterpretationState='Unavailable'
                    RealTimeIsUniversal=$null; FirmwareClockValue=$null
                    FirmwareClockState='Unavailable'; Detail='unavailable'
                } }
            Mock Test-RecoveryTimeNetworkAvailable { $false }
            Mock Resolve-RecoveryOfflineWindowsTimeZoneContext { [pscustomobject]@{
                    State='Detected'; TimeZoneId='Pacific Standard Time'
                    WindowsRoot='C:\Windows'; ExpectedUtcOffsetMinutes=-420
                    DstState='Active'; Detail='read only'
                } }
            Mock Set-RecoveryRuntimeTimeZone { [pscustomobject]@{
                    Applied=$true; Mechanism='Set-TimeZone'
                } }
            Mock Set-RecoverySystemClockUtc {}

            $result = Initialize-RecoveryTime

            $result.TimeSource | Should -Be 'OfflineWindows'
            $result.TimeSourceConfidence | Should -Be 'LocallyAuthoritative'
            $result.TimestampsTrusted | Should -BeFalse
            $result.TimeZoneContextApplied | Should -BeTrue
            $result.ClockCorrectionAttempted | Should -BeFalse
            $result.ClockCorrectionApplied | Should -BeFalse
            $result.ClockCorrectionDelta | Should -BeNullOrEmpty
            $result.PostCorrectionUtcTime | Should -Be `
                ([DateTime]'2026-03-08T07:00:01Z')
            Should -Invoke Set-RecoveryRuntimeTimeZone -Times 1 `
                -ParameterFilter { $TimeZoneId -eq 'Pacific Standard Time' }
            Should -Invoke Set-RecoverySystemClockUtc -Times 0
        }
    }

    It 'handles fully offline operation without an offline Windows installation' {
        InModuleScope Recovery.Time {
            Mock Test-RecoveryTimeNetworkAvailable { $false }
            Mock Get-RecoveryOfflineWindowsCandidates { @() }
            Mock Set-RecoverySystemClockUtc {}

            $result = Initialize-RecoveryTime

            $result.NetworkAvailable | Should -BeFalse
            $result.OfflineWindowsTimeZoneState | Should -Be `
                'NoInstallationDetected'
            $result.TimeSource | Should -Be 'FirmwareOrRuntimeClock'
            $result.TimeSourceConfidence | Should -Be 'Unvalidated'
            $result.TimestampsTrusted | Should -BeFalse
            $result.ClockCorrectionAttempted | Should -BeFalse
            Should -Invoke Set-RecoverySystemClockUtc -Times 0
        }
    }

    It 'does not synthesize a one-hour correction across a DST transition' {
        InModuleScope Recovery.Time {
            $script:snapshot = 0
            Mock Get-RecoverySystemClockSnapshot {
                $script:snapshot++
                if ($script:snapshot -eq 1) {
                    return [pscustomobject]@{
                        RuntimeLocalTime=[DateTime]'2026-03-08T01:59:59'
                        RuntimeUtcTime=[DateTime]'2026-03-08T06:59:59Z'
                        RuntimeDateTimeOffset=[DateTimeOffset]'2026-03-08T01:59:59-05:00'
                        GetDateValue=[DateTime]'2026-03-08T01:59:59'
                        DateTimeUtcNow=[DateTime]'2026-03-08T06:59:59Z'
                        TimeZoneId='Eastern Standard Time'; UtcOffsetMinutes=-300
                        DstState='Inactive'; DaylightSavingActive=$false
                    }
                }
                return [pscustomobject]@{
                    RuntimeLocalTime=[DateTime]'2026-03-08T03:00:00'
                    RuntimeUtcTime=[DateTime]'2026-03-08T07:00:00Z'
                    RuntimeDateTimeOffset=[DateTimeOffset]'2026-03-08T03:00:00-04:00'
                    GetDateValue=[DateTime]'2026-03-08T03:00:00'
                    DateTimeUtcNow=[DateTime]'2026-03-08T07:00:00Z'
                    TimeZoneId='Eastern Standard Time'; UtcOffsetMinutes=-240
                    DstState='Active'; DaylightSavingActive=$true
                }
            }
            Mock Get-RecoveryRuntimeRtcContext { [pscustomobject]@{
                    RtcInterpretation='LocalTimeDefault'; RtcInterpretationState='RegistryDefault'
                    RealTimeIsUniversal=$false; FirmwareClockValue=$null
                    FirmwareClockState='Unavailable'; Detail='default'
                } }
            Mock Test-RecoveryTimeNetworkAvailable { $false }
            Mock Resolve-RecoveryOfflineWindowsTimeZoneContext { [pscustomobject]@{
                    State='Detected'; TimeZoneId='Eastern Standard Time'
                    WindowsRoot='C:\Windows'; ExpectedUtcOffsetMinutes=-240
                    DstState='Active'; Bias=300; StandardBias=0; DaylightBias=-60
                    ActiveTimeBias=240; Detail='read only'
                } }
            Mock Set-RecoverySystemClockUtc {}

            $result = Initialize-RecoveryTime

            $result.PreCorrectionUtcTime | Should -Be `
                ([DateTime]'2026-03-08T06:59:59Z')
            $result.PostCorrectionUtcTime | Should -Be `
                ([DateTime]'2026-03-08T07:00:00Z')
            $result.ClockCorrectionApplied | Should -BeFalse
            $result.ClockCorrectionDelta | Should -BeNullOrEmpty
            $result.OfflineWindowsBias | Should -Be 300
            $result.OfflineWindowsDaylightBias | Should -Be -60
            $result.OfflineWindowsExpectedUtcOffsetMinutes | Should -Be -240
            Should -Invoke Set-RecoverySystemClockUtc -Times 0
        }
    }

    It 'reports and applies one offline timezone mismatch without compensating UTC' {
        InModuleScope Recovery.Time {
            Mock Get-RecoverySystemClockSnapshot { [pscustomobject]@{
                    RuntimeLocalTime=[DateTime]'2026-01-01T12:00:00'
                    RuntimeUtcTime=[DateTime]'2026-01-01T12:00:00Z'
                    RuntimeDateTimeOffset=[DateTimeOffset]'2026-01-01T12:00:00Z'
                    GetDateValue=[DateTime]'2026-01-01T12:00:00'
                    DateTimeUtcNow=[DateTime]'2026-01-01T12:00:00Z'
                    TimeZoneId='UTC'; UtcOffsetMinutes=0
                    DstState='Inactive'; DaylightSavingActive=$false
                } }
            Mock Get-RecoveryRuntimeRtcContext { [pscustomobject]@{
                    RtcInterpretation='Unknown'; RtcInterpretationState='Unavailable'
                    RealTimeIsUniversal=$null; FirmwareClockValue=$null
                    FirmwareClockState='Unavailable'; Detail='unavailable'
                } }
            Mock Test-RecoveryTimeNetworkAvailable { $false }
            Mock Resolve-RecoveryOfflineWindowsTimeZoneContext { [pscustomobject]@{
                    State='Detected'; TimeZoneId='Pacific Standard Time'
                    WindowsRoot='C:\Windows'; ExpectedUtcOffsetMinutes=-480
                    DstState='Inactive'; Detail='read only'
                } }
            Mock Set-RecoveryRuntimeTimeZone { [pscustomobject]@{
                    Applied=$true; Mechanism='Set-TimeZone'
                } }

            $result = Initialize-RecoveryTime

            $result.OfflineWindowsTimeZoneState | Should -Be 'LocallyAuthoritative'
            $result.OfflineWindowsTimeZoneMismatch | Should -BeTrue
            $result.Warnings -join ' ' | Should -Match 'differed from runtime timezone'
            $result.Warnings -join ' ' | Should -Match 'no absolute clock correction'
            $result.ClockCorrectionApplied | Should -BeFalse
            Should -Invoke Set-RecoveryRuntimeTimeZone -Times 1
        }
    }

    It 'preserves the original offset and records both timezone contexts' {
        InModuleScope Recovery.Time {
            $script:snapshot = 0
            Mock Get-RecoverySystemClockSnapshot {
                $script:snapshot++
                if ($script:snapshot -eq 1) {
                    return [pscustomobject]@{
                        RuntimeLocalTime=[DateTime]'2026-09-11T19:38:26'
                        RuntimeUtcTime=[DateTime]'2026-09-12T03:38:26Z'
                        RuntimeDateTimeOffset=[DateTimeOffset]'2026-09-11T19:38:26-08:00'
                        GetDateValue=[DateTime]'2026-09-11T19:38:26'
                        DateTimeUtcNow=[DateTime]'2026-09-12T03:38:26Z'
                        TimeZoneId='Pacific Standard Time'; UtcOffsetMinutes=-480
                        DstState='Inactive'; DaylightSavingActive=$false
                    }
                }
                return [pscustomobject]@{
                    RuntimeLocalTime=[DateTime]'2026-09-11T23:38:27'
                    RuntimeUtcTime=[DateTime]'2026-09-12T03:38:27Z'
                    RuntimeDateTimeOffset=[DateTimeOffset]'2026-09-11T23:38:27-04:00'
                    GetDateValue=[DateTime]'2026-09-11T23:38:27'
                    DateTimeUtcNow=[DateTime]'2026-09-12T03:38:27Z'
                    TimeZoneId='Eastern Standard Time'; UtcOffsetMinutes=-240
                    DstState='Active'; DaylightSavingActive=$true
                }
            }
            Mock Get-RecoveryRuntimeRtcContext { [pscustomobject]@{
                    RtcInterpretation='LocalTimeDefault'; RtcInterpretationState='RegistryDefault'
                    RealTimeIsUniversal=$false; FirmwareClockValue=$null
                    FirmwareClockState='Unavailable'; Detail='default'
                } }
            Mock Test-RecoveryTimeNetworkAvailable { $false }
            Mock Resolve-RecoveryOfflineWindowsTimeZoneContext { [pscustomobject]@{
                    State='Detected'; TimeZoneId='Eastern Standard Time'
                    WindowsRoot='C:\Windows'; ExpectedUtcOffsetMinutes=-240
                    DstState='Active'; Detail='read only'
                } }
            Mock Set-RecoveryRuntimeTimeZone { [pscustomobject]@{
                    Applied=$true; Mechanism='Set-TimeZone'
                } }

            $result = Initialize-RecoveryTime

            $result.InitialRuntimeTimeZoneId | Should -Be 'Pacific Standard Time'
            $result.InitialRuntimeUtcOffsetMinutes | Should -Be -480
            $result.InitialRuntimeDstState | Should -Be 'Inactive'
            $result.PreCorrectionLocalTime |
                Should -Be '2026-09-11T19:38:26.0000000-08:00'
            $result.PreCorrectionDateTimeOffset |
                Should -Be '2026-09-11T19:38:26.0000000-08:00'
            $result.PostCorrectionLocalTime |
                Should -Be '2026-09-11T23:38:27.0000000-04:00'
            $result.RuntimeTimeZoneMatchesOfflineWindows | Should -BeTrue
            $result.TimeZoneContextUtcElapsed.TotalSeconds | Should -Be 1
            $result.ClockCorrectionAttempted | Should -BeFalse
            $result.ClockCorrectionApplied | Should -BeFalse
            $result.ClockCorrectionDelta | Should -BeNullOrEmpty
        }
    }

    It 'reports malformed offline time data without changing the clock' {
        InModuleScope Recovery.Time {
            Mock Test-RecoveryTimeNetworkAvailable { $false }
            Mock Get-RecoveryOfflineWindowsCandidates { [pscustomobject]@{
                    WindowsRoot='C:\Windows'
                    SystemHivePath='C:\Windows\System32\config\SYSTEM'
                } }
            Mock Read-RecoveryOfflineWindowsTimeContext {
                throw 'offline timezone data is malformed'
            }
            Mock Set-RecoverySystemClockUtc {}
            Mock Set-RecoveryRuntimeTimeZone {}

            $result = Initialize-RecoveryTime

            $result.OfflineWindowsTimeZoneState | Should -Be 'AssessmentFailed'
            $result.OfflineWindowsTimeZoneId | Should -BeNullOrEmpty
            $result.Warnings -join ' ' | Should -Match `
                'Offline Windows time context could not be assessed'
            $result.TimestampsTrusted | Should -BeFalse
            Should -Invoke Set-RecoverySystemClockUtc -Times 0
            Should -Invoke Set-RecoveryRuntimeTimeZone -Times 0
        }
    }

    It 'upgrades timestamp trust only after successful network synchronization' {
        InModuleScope Recovery.Time {
            $script:snapshot = 0
            Mock Get-RecoverySystemClockSnapshot {
                $script:snapshot++
                $utc = if ($script:snapshot -eq 1) {
                    [DateTime]'2026-01-01T11:58:00Z'
                }
                else { [DateTime]'2026-01-01T12:00:00Z' }
                [pscustomobject]@{
                    RuntimeLocalTime=$utc; RuntimeUtcTime=$utc
                    RuntimeDateTimeOffset=[DateTimeOffset]$utc; GetDateValue=$utc
                    DateTimeUtcNow=$utc; TimeZoneId='UTC'; UtcOffsetMinutes=0
                    DstState='Inactive'; DaylightSavingActive=$false
                }
            }
            Mock Get-RecoveryRuntimeRtcContext { [pscustomobject]@{
                    RtcInterpretation='Unknown'; RtcInterpretationState='Unavailable'
                    RealTimeIsUniversal=$null; FirmwareClockValue=$null
                    FirmwareClockState='Unavailable'; Detail='unavailable'
                } }
            Mock Test-RecoveryTimeNetworkAvailable { $true }
            Mock Invoke-RecoveryTimeSynchronization { [pscustomobject]@{
                    Attempted=$true; Succeeded=$true
                    Mechanism='TestNtp'; Detail='ok'
                } }
            Mock Resolve-RecoveryOfflineWindowsTimeZoneContext { [pscustomobject]@{
                    State='NoInstallationDetected'; TimeZoneId=$null
                    WindowsRoot=$null; Detail='none'
                } }

            $result = Initialize-RecoveryTime

            $result.TimeSource | Should -Be 'NetworkTime'
            $result.TimeSourceConfidence | Should -Be 'Trusted'
            $result.TimestampsTrusted | Should -BeTrue
            $result.ClockCorrectionAttempted | Should -BeTrue
            $result.ClockCorrectionApplied | Should -BeTrue
            $result.ClockCorrectionSource | Should -Be 'NetworkTime'
            $result.ClockCorrectionDelta.TotalMinutes | Should -Be 2
            $result.PreviousTimeSource | Should -Be 'FirmwareOrRuntimeClock'
        }
    }

    It 'promotes a previous offline authority when network synchronization later succeeds' {
        InModuleScope Recovery.Time {
            Mock Test-RecoveryTimeNetworkAvailable { $false }
            Mock Resolve-RecoveryOfflineWindowsTimeZoneContext { [pscustomobject]@{
                    State='Detected'; TimeZoneId='Eastern Standard Time'
                    WindowsRoot='C:\Windows'; Detail='one installation'
                } }
            Mock Set-RecoveryRuntimeTimeZone { [pscustomobject]@{
                    Applied=$true; Mechanism='TestTimeZone'
                } }
            $first = Initialize-RecoveryTime -Force
            $first.TimeSourceConfidence | Should -Be 'LocallyAuthoritative'

            Mock Test-RecoveryTimeNetworkAvailable { $true }
            Mock Invoke-RecoveryTimeSynchronization { [pscustomobject]@{
                    Attempted=$true; Succeeded=$true; Mechanism='Ntp'; Detail='ok'
                } }
            $second = Initialize-RecoveryTime -Force
            $second.TimeSource | Should -Be 'NetworkTime'
            $second.TimeSourceConfidence | Should -Be 'Trusted'
            $second.PreviousTimeSource | Should -Be 'OfflineWindows'
        }
    }

    It 'records synchronization failure and leaves timestamps untrusted' {
        InModuleScope Recovery.Time {
            Mock Test-RecoveryTimeNetworkAvailable { $true }
            Mock Invoke-RecoveryTimeSynchronization { throw 'sync failed' }
            Mock Get-RecoveryOfflineWindowsCandidates { @() }
            $result = Initialize-RecoveryTime
            $result.SynchronizationAttempted | Should -BeTrue
            $result.SynchronizationSucceeded | Should -BeFalse
            $result.SynchronizationDetail | Should -Be 'sync failed'
            $result.TimestampsTrusted | Should -BeFalse
        }
    }

    It 'marks an implausible clock untrusted without blocking' {
        InModuleScope Recovery.Time {
            Mock Get-RecoverySystemClockSnapshot { [pscustomobject]@{
                    RuntimeLocalTime=[DateTime]'2001-01-01'
                    RuntimeUtcTime=[DateTime]'2001-01-01Z'
                    RuntimeDateTimeOffset=[DateTimeOffset]'2001-01-01Z'
                    GetDateValue=[DateTime]'2001-01-01'
                    DateTimeUtcNow=[DateTime]'2001-01-01Z'
                    TimeZoneId='UTC'; UtcOffsetMinutes=0
                    DstState='Inactive'; DaylightSavingActive=$false
                } }
            Mock Test-RecoveryTimeNetworkAvailable { $false }
            Mock Get-RecoveryOfflineWindowsCandidates { @() }
            $result = Initialize-RecoveryTime
            $result.ClockPlausible | Should -BeFalse
            $result.TimestampsTrusted | Should -BeFalse
            $result.Warnings -join ' ' | Should -Match 'implausible'
        }
    }

    It 'requires exact confirmation for technician-supplied correction' {
        InModuleScope Recovery.Time {
            Mock Set-RecoverySystemClockUtc {}
            $plan = New-RecoveryManualTimeCorrectionPlan `
                -CorrectTime ([DateTimeOffset]'2026-09-07T12:00:00-04:00')

            { Set-RecoveryManualTime -Plan $plan -ConfirmationText 'wrong' } |
                Should -Throw '*does not exactly match*'
            Should -Invoke Set-RecoverySystemClockUtc -Times 0
            $plan.RequiredConfirmation | Should -Be `
                'SET TIME 2026-09-07T16:00:00Z'
        }
    }

    It 'records a confirmed technician correction as its own time source' {
        InModuleScope Recovery.Time {
            Mock Get-RecoverySystemClockSnapshot { [pscustomobject]@{
                    RuntimeLocalTime=[DateTime]'2026-09-07T12:00:00'
                    RuntimeUtcTime=[DateTime]'2026-09-07T16:00:00Z'
                    RuntimeDateTimeOffset=[DateTimeOffset]'2026-09-07T12:00:00-04:00'
                    GetDateValue=[DateTime]'2026-09-07T12:00:00'
                    DateTimeUtcNow=[DateTime]'2026-09-07T16:00:00Z'
                    TimeZoneId='Eastern Standard Time'; UtcOffsetMinutes=-240
                    DstState='Active'; DaylightSavingActive=$true
                } }
            Mock Set-RecoverySystemClockUtc {}
            Mock Initialize-RecoveryTime { [pscustomobject]@{
                    TimeSource='FirmwareOrRuntimeClock'; TimeSourceConfidence='Unvalidated'
                    TimestampsTrusted=$false; PreCorrectionLocalTime=$null
                    PreCorrectionUtcTime=$null; PostCorrectionLocalTime=$null
                    PostCorrectionUtcTime=$null; ClockCorrectionAttempted=$false
                    ClockCorrectionApplied=$false; ClockCorrectionDelta=$null
                    ClockCorrectionSource=$null
                    InitialRuntimeLocalTime=$null; InitialRuntimeUtcTime=$null
                    InitialRuntimeTimeZoneId=$null; InitialRuntimeUtcOffsetMinutes=$null
                    InitialRuntimeDstState=$null; PreCorrectionDateTimeOffset=$null
                    PostCorrectionDateTimeOffset=$null
                    Warnings=@('System time could not be validated. Evidence timestamps may be inaccurate.', 'Keep unrelated diagnostic')
                } }
            $plan = New-RecoveryManualTimeCorrectionPlan `
                -CorrectTime ([DateTimeOffset]'2026-09-07T12:00:00-04:00')

            $result = Set-RecoveryManualTime -Plan $plan `
                -ConfirmationText $plan.RequiredConfirmation

            $result.TimeSource | Should -Be 'TechnicianSupplied'
            $result.TimeSourceConfidence | Should -Be 'TechnicianConfirmed'
            $result.TimestampsTrusted | Should -BeTrue
            $result.ClockCorrectionApplied | Should -BeTrue
            $result.ClockCorrectionSource | Should -Be 'TechnicianSupplied'
            $result.Warnings | Should -HaveCount 1
            $result.Warnings[0] | Should -Be 'Keep unrelated diagnostic'
            Should -Invoke Set-RecoverySystemClockUtc -Times 1
        }
    }

    It 'rejects a manual plan whose target was changed after confirmation was issued' {
        InModuleScope Recovery.Time {
            Mock Set-RecoverySystemClockUtc {}
            $plan = New-RecoveryManualTimeCorrectionPlan `
                -CorrectTime ([DateTimeOffset]'2026-09-07T12:00:00-04:00')
            $confirmation = $plan.RequiredConfirmation
            $plan.TargetUtcTime = [DateTime]'2026-09-08T16:00:00Z'

            { Set-RecoveryManualTime -Plan $plan `
                    -ConfirmationText $confirmation } |
                Should -Throw '*target or confirmation was modified*'
            Should -Invoke Set-RecoverySystemClockUtc -Times 0
        }
    }

    It 'is idempotent after initialization' {
        InModuleScope Recovery.Time {
            Mock Test-RecoveryTimeNetworkAvailable { $false }
            Mock Get-RecoveryOfflineWindowsCandidates { @() }
            $first = Initialize-RecoveryTime
            $second = Initialize-RecoveryTime
            $second | Should -Be $first
            Should -Invoke Test-RecoveryTimeNetworkAvailable -Times 1
        }
    }

    It 'validates matching runtime UTC through SNTP without setting the clock' {
        InModuleScope Recovery.Time {
            Mock Get-RecoverySystemClockSnapshot { [pscustomobject]@{
                RuntimeLocalTime=[DateTime]'2026-09-13T12:00:00'; RuntimeUtcTime=[DateTime]'2026-09-13T16:00:00Z'
                RuntimeDateTimeOffset=[DateTimeOffset]'2026-09-13T12:00:00-04:00'; TimeZoneId='Eastern Standard Time'
            } }
            Mock Get-RecoveryNetworkTimeReference { [pscustomobject]@{
                ReferenceUtcTime=[DateTime]'2026-09-13T16:00:02Z'; Delta=[TimeSpan]::FromSeconds(2)
                SelectedServer='time.example'; Samples=@([pscustomobject]@{Stratum=2})
            } }
            Mock Set-RecoverySystemClockUtc {}
            $result=Invoke-RecoveryTimeSynchronization
            $result.Succeeded | Should -BeTrue
            $result.CorrectionAttempted | Should -BeFalse
            $result.ReferenceUtcTime | Should -Be ([DateTime]'2026-09-13T16:00:02Z')
            Should -Invoke Set-RecoverySystemClockUtc -Times 0
        }
    }

    It 'corrects a runtime clock ahead by approximately one day' {
        InModuleScope Recovery.Time {
            $script:clockReads=0
            Mock Get-RecoverySystemClockSnapshot {
                $script:clockReads++
                $utc=if ($script:clockReads -eq 1) {[DateTime]'2026-09-14T16:00:00Z'} else {[DateTime]'2026-09-13T16:00:00Z'}
                [pscustomobject]@{RuntimeLocalTime=$utc;RuntimeUtcTime=$utc;RuntimeDateTimeOffset=[DateTimeOffset]$utc;TimeZoneId='UTC'}
            }
            Mock Get-RecoveryNetworkTimeReference { [pscustomobject]@{
                ReferenceUtcTime=[DateTime]'2026-09-13T16:00:00Z';Delta=[TimeSpan]::FromDays(-1)
                SelectedServer='time.example';Samples=@()
            } }
            Mock Set-RecoverySystemClockUtc {}
            $result=Invoke-RecoveryTimeSynchronization
            $result.Succeeded | Should -BeTrue
            $result.CorrectionAttempted | Should -BeTrue
            $result.CorrectionSucceeded | Should -BeTrue
            $result.Delta.TotalDays | Should -Be -1
            Should -Invoke Set-RecoverySystemClockUtc -Times 1 -ParameterFilter {
                $UtcTime -eq [DateTime]'2026-09-13T16:00:00Z'
            }
        }
    }

    It 'corrects a runtime clock behind trusted network UTC' {
        InModuleScope Recovery.Time {
            Mock Get-RecoverySystemClockSnapshot { [pscustomobject]@{
                RuntimeLocalTime=[DateTime]'2026-09-12T16:00:00';RuntimeUtcTime=[DateTime]'2026-09-12T16:00:00Z'
                RuntimeDateTimeOffset=[DateTimeOffset]'2026-09-12T16:00:00Z';TimeZoneId='UTC'} }
            Mock Get-RecoveryNetworkTimeReference { [pscustomobject]@{
                ReferenceUtcTime=[DateTime]'2026-09-13T16:00:00Z';Delta=[TimeSpan]::FromDays(1)
                SelectedServer='time.example';Samples=@()
            } }
            Mock Set-RecoverySystemClockUtc {}
            (Invoke-RecoveryTimeSynchronization).CorrectionSucceeded | Should -BeTrue
            Should -Invoke Set-RecoverySystemClockUtc -Times 1
        }
    }

    It 'continues untrusted when SNTP lookup fails even if w32tm is absent' {
        InModuleScope Recovery.Time {
            Mock Get-RecoveryNetworkTimeReference { throw 'UDP 123 unavailable' }
            Mock Get-Command { $null } -ParameterFilter { $Name -eq 'w32tm.exe' }
            $result=Invoke-RecoveryTimeSynchronization
            $result.Attempted | Should -BeTrue
            $result.Succeeded | Should -BeFalse
            $result.Mechanism | Should -Be 'SntpUdp'
            $result.Detail | Should -Match 'UDP 123 unavailable'
        }
    }

    It 'records failed automatic correction without trusting timestamps' {
        InModuleScope Recovery.Time {
            Mock Get-RecoveryNetworkTimeReference { [pscustomobject]@{
                ReferenceUtcTime=[DateTime]'2026-09-13T16:00:00Z';Delta=[TimeSpan]::FromHours(-12)
                SelectedServer='time.example';Samples=@()
            } }
            Mock Set-RecoverySystemClockUtc { throw 'access denied' }
            $result=Invoke-RecoveryTimeSynchronization
            $result.Succeeded | Should -BeFalse
            $result.CorrectionAttempted | Should -BeTrue
            $result.CorrectionSucceeded | Should -BeFalse
            $result.Detail | Should -Match 'access denied'
        }
    }
}
