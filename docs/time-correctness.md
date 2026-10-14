# Time correctness

Time handling separates four facts that must never be collapsed: the clock
currently exposed by firmware/runtime, timezone and DST interpretation,
authority for the absolute instant, and whether evidence timestamps are
trusted.

## Verified Windows and WinPE model

Microsoft documents Windows system time as UTC-based and says it initializes
from the real-time clock during startup. Microsoft's Windows manufacturing
guidance also documents the Windows default of treating the CMOS clock as local
time and warns against changing it for DST. The runtime registry can override
that interpretation with `RealTimeIsUniversal`. These are related facts, not a
license to infer or correct an absolute instant from a timezone.

- [System Time](https://learn.microsoft.com/windows/win32/sysinfo/system-time)
- [Manufacturing Windows Engineering Guide](https://learn.microsoft.com/windows-hardware/manufacture/desktop/manufacturing-windows-engineering-guide?view=windows-11)
- [TIME_ZONE_INFORMATION](https://learn.microsoft.com/windows/win32/api/timezoneapi/ns-timezoneapi-time_zone_information)
- [tzutil](https://learn.microsoft.com/windows-server/administration/windows-commands/tzutil)
- [Set-TimeZone](https://learn.microsoft.com/powershell/module/microsoft.powershell.management/set-timezone)

Before any correction the provider independently records `Get-Date`,
`[DateTime]::UtcNow`, `[DateTimeOffset]::Now`, runtime local/UTC values, runtime
timezone, effective offset and DST state. It reads runtime
`RealTimeIsUniversal` when available. There is no supported direct
firmware-clock value in this platform, so `FirmwareClockValue` remains null and
`FirmwareClockState` is `Unavailable`; it is never fabricated.

For one unambiguous offline Windows installation, the provider temporarily
loads its SYSTEM hive read-only and records `TimeZoneKeyName`, `Bias`,
`StandardBias`, `DaylightBias`, `ActiveTimeBias`,
`DynamicDaylightTimeDisabled`, and `RealTimeIsUniversal` when present. Microsoft
defines standard/daylight bias as additions to the base bias. The platform uses
the operating system's timezone rules to calculate one expected effective
offset; it does not add the bias values again.

The physical evidence available for the 2026-09-07 issue proves that offline
Windows timezone discovery preceded an approximately one-hour apparent shift.
It does not contain enough before/after UTC and RTC observations to prove
whether the absolute UTC clock moved or whether enabling timezone/DST context
only changed local display interpretation. The prior startup path automatically
applied the offline timezone after network validation failed, so it could make
the displayed clock less correct without authority. That unsafe path has been
removed.

## Automatic behavior

When synchronization is enabled and a usable network interface is detected,
startup immediately sends a small RFC-compatible SNTP request directly over
UDP 123 without a menu action. No discovery wait delays offline startup. It
retries one failed lookup after one second to allow boot networking to settle. It
queries a configurable provider-neutral list (`time.cloudflare.com`,
`time.google.com`, and `time.windows.com` by default), validates server mode,
leap state, stratum, transmit timestamp, and the echoed request timestamp, then
uses the median valid response. This requires only .NET APIs present in Windows
PowerShell 5.1 and does not depend on `w32tm.exe` or the Windows Time service.

The provider records the original local/UTC values, every valid sample and
failure, selected provider/reference UTC, round-trip time, calculated delta,
mechanism, correction attempt/result, and corrected local/UTC values. A delta
within five seconds validates the existing clock without setting it. A larger
delta of at most seven days is corrected with `Set-Date`; the one-day-ahead
physical failure is therefore within policy. A delta beyond policy is recorded
but not automatically applied. Only a validated clock, or a successful
in-policy correction, produces:

```text
TimeSource = NetworkTime
TimeSourceConfidence = Trusted
TimestampsTrusted = true
```

Lookup or correction failure leaves timestamps untrusted, emits one concise
warning, and never blocks recovery work. Evidence collected after successful
correction uses the corrected runtime clock for both fields and filenames.

Without an authoritative source, including a machine with no NIC, startup
makes no absolute clock correction. It may apply the configured Eastern display
timezone or one detected offline Windows timezone, and reports:

```text
TimeSource = FirmwareOrRuntimeClock
TimeSourceConfidence = Unvalidated
TimestampsTrusted = false
ClockCorrectionAttempted = false
ClockCorrectionApplied = false
```

Offline Windows timezone data remains visible as expected display context. A
mismatch with the WinPE runtime is reported and never silently compensated.
Malformed or ambiguous offline data is also reported without mutation.

When exactly one offline Windows installation is detected and network time is
unavailable, its timezone/DST/RTC configuration is locally authoritative for
WinPE display context. The runtime applies that timezone with `tzutil.exe`, or
PowerShell 5.1 `Set-TimeZone` when the executable is absent. It performs no
offset compensation, does not set UTC, and does not count the context change as
a clock correction. Evidence records `OfflineWindows / LocallyAuthoritative`
while timestamps remain explicitly untrusted until a clock source is confirmed.

`Set-RecoveryRuntimeTimeZone` contains no clock setter. The long-term invariant is:

> Timezone context alone can never authorize an absolute clock correction.

## Technician-supplied offline correction

The Time & Date menu provides Set Date, Set Time, Set Time Zone, Synchronize
from Network, Detailed Time Status, and Back. Date/time edits display a plan
and require its exact confirmation. Ambiguous or invalid DST times require an
explicit DateTimeOffset through the diagnostic shell. Manual timezone changes
record technician timezone provenance separately from absolute-clock trust.

The Home page and `Get-RecoveryTimeStatus` expose current local and UTC values,
RTC interpretation, runtime and offline timezone/DST context, source,
confidence, trust, and correction state. Normal discovery never prompts.

When a technician has an independent correct time, use
`New-RecoveryManualTimeCorrectionPlan` with a `DateTimeOffset`. Review its
current and target UTC values and reason, then call `Set-RecoveryManualTime`
while manually typing its exact `SET TIME ...Z` confirmation. The executor
rejects an invalid identity, changed target, inconsistent offset/UTC pair, or
non-exact confirmation before invoking `Set-Date`.

A successful manual correction records `TechnicianSupplied`,
`TechnicianConfirmed`, trusted timestamps, pre/post values, delta and source.
It is stronger than timezone inference but remains distinguishable from trusted
network time in evidence. Once confirmed, the state removes the earlier generic
unvalidated-time warning while preserving unrelated diagnostics.

Evidence emits date/time values as round-trip ISO 8601 strings. UTC values keep
their `Z` suffix and `DateTimeOffset` values keep their explicit offset; Windows
PowerShell's legacy `/Date(...)` representation is not used. Signed registry
timezone biases are normalized before reporting (for example, the DWORD encoding
of `-60` is reported as `-60`, not `4294967236`).

Timezone transitions preserve the initial runtime timezone ID, UTC offset, DST
state, and an ISO 8601 offset string captured at observation time, plus the
post-transition context and elapsed UTC. Historical offset strings are frozen
before applying a new timezone so neither runtime timezone caching nor later
serialization can relabel the earlier wall clock. Command-result detachment
also preserves typed `DateTimeOffset` values instead of round-tripping through
Windows PowerShell 5.1 JSON conversion.
This prevents a later timezone change from relabeling an earlier wall-clock value
with the new offset and makes display-context changes independently auditable.

## Required physical requalification

Boot the next WIM once without networking and once with wired DHCP. The offline
run must continue with untrusted timestamps. The connected run must record an
SNTP reference and delta, correct an intentionally wrong in-policy clock, mark
timestamps trusted, and name subsequently dumped evidence using corrected UTC.
Also confirm timezone/DST fields remain correct independently of the absolute
clock and that manual correction remains available.

## Explicit network synchronization (2026-10-10)

The Time & Date menu's Synchronize from Network action now requests a fresh
SNTP lookup and allows corrections beyond the seven-day automatic startup
limit. It attempts lookup even when adapter discovery is unavailable and
prints success/failure and the underlying reason. The boot profile now enables
large automatic corrections as well (2026-10-11). Failed lookup or failed clock-setting does not
mark timestamps trusted. This action changes only the recovery runtime clock.

Networking module initialization automatically retries time initialization if
the earlier time state was untrusted. It uses the boot configuration and skips
the extra synchronization if time was already validated. Bootstrap returns the
latest time state after module initialization.

Eastern timezone default (2026-10-11): the boot profile uses Windows timezone
Eastern Standard Time with normal DST rules. One unambiguous offline Windows
timezone corrects that default when different, independently of network UTC
synchronization. When there is no single offline Windows installation, the zone the
network reports for the connection is used instead (2026-10-14): a bounded HTTPS
lookup against a public IP-location service (`ipwho.is`, then `ipinfo.io`) returns an
IANA zone that is mapped to a Windows zone from a built-in table. The service sees only
the connection's public IP address, nothing from this machine, and nothing is logged.
Priority is offline Windows, then network location, then the Eastern default, which
also applies when the lookup is disabled (`NetworkTimeZoneLookupEnabled`), fails, or
reports an unmapped zone. Home shows `Zone source`. Timezone selection never derives or
sets UTC. Included and native-qualified in CaptureReady (offline and default rules);
the network lookup requires a new build and VM qualification.
