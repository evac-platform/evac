# Testing and qualification

Passing source tests does not establish that a generated WIM boots or that a
recovery workflow is safe. Release notes must state the exact levels completed.

## Level 1: source validation

Runs on Linux where practical: repository policy, prohibited-artifact checks,
PowerShell parsing, Pester with mocked host mutation, schema and contract tests,
planning/safety logic, bounded repository discovery, disposable catalog-state
classification, confirmed repository lifecycle behavior in disposable test
directories, and documentation links.

### Windows source tests: host module-path isolation

Use Windows PowerShell 5.1 for the supported Windows-host run. Open a fresh
`powershell.exe -NoProfile` session, change to the repository root, and run the
commands below. A separate PowerShell 7 session can use the same setup for an
additional cross-host run. Set these variables only in the disposable test
process; do not persist them to a profile, user or machine environment.

```powershell
# Resolve this host's utility commands before changing the child search path.
Import-Module Microsoft.PowerShell.Utility, Microsoft.PowerShell.Management
$windowsModulePaths = @(
    (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'WindowsPowerShell\Modules')
    (Join-Path $env:ProgramFiles 'WindowsPowerShell\Modules')
    (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\Modules')
)
$env:PSModulePath = $windowsModulePaths -join [IO.Path]::PathSeparator
$env:WindowsPowerShellPSModulePath = $env:PSModulePath
Import-Module Pester -MinimumVersion 5.5.0
Invoke-Pester -Path ./tests/unit -CI
```

For routine changes, run only the Pester files that cover the changed code, for
example `Invoke-Pester -Path ./tests/unit/<Affected>.Tests.ps1 -CI`, plus the quick
repository and syntax checks; the full suite is reserved for shared-infrastructure
changes or an explicit request (see AGENTS.md).

If the checked-out branch includes `tools/Invoke-UnitTests.ps1`, a PowerShell 7.2+
session can run that sharded runner instead of the final `Invoke-Pester` command.
Apply the environment setup inside the already-running PowerShell 7 process
before starting the runner. Setting it only in an outer launcher can let host
startup reconstruct an unsuitable path. The runner removes its own PowerShell 7
module directory, but desktop/cached runtimes can contribute additional host
paths under different aliases; the explicit Windows paths avoid that ambiguity.
Linux CI uses its checked-in mock-binding setup; do not apply these Windows paths
on Linux. Tests remain mandatory and must not be skipped to hide host failures.

#### Observed Builder inspection failure

The affected test is `Builder shell and script set boundaries.Windows inspection
process.loads the selected payload in a different process without importing it
into the caller`, in `tests/unit/Scout.BuilderRoots.Tests.ps1`.

Its worker is a separate inbox Windows PowerShell 5.1 process started through
`ProcessStartInfo`, inheriting the parent's module environment. A PowerShell 7
test host can supply incompatible host module directories. The observed worker
then failed with `The term 'Import-PowerShellDataFile' is not recognized`, which
the parent surfaced as `Script inspection failed`.

This is a test-host/module-resolution failure, separate from the VHDX Int32
progress overflow. On 2026-12-02, an initial PowerShell 7 full run reported 1,375
passed, one failed and one skipped; all five Builder roots tests passed after
the process-local module environment was corrected. The Windows PowerShell 5.1
full run passed 1,376 tests with one skipped. See the
[original qualification record](qualification/2026-12-02-vhdx-progress-overflow.md).
A later consolidation check reproduced the single failure when launched through
the desktop/cached runtime without explicit isolation.

The subsequent complete consolidation run used PowerShell 7.6.9, Pester 6.1.0
and the explicit process-local Windows module paths above. All 1,377 tests were
accounted for: 1,376 passed, zero failed and one skipped across eight isolated
shards in 315.3 seconds. The sharded runner and mock-binding setup from current
`main` were used only as validation tooling under ignored `work/`; no runner or
runtime implementation was merged into the VHDX branch for this check. This is
a clean full-suite result, distinct from the earlier focused rerun.

After fixing the environment, rerun the affected file to diagnose the cause,
then run the complete suite before claiming a clean full-suite result. Record
the host/version, full versus focused scope, counts, skips and any environment
adjustment. A passing focused rerun does not turn the earlier failed full run
into a passing full run. Investigate any remaining failure rather than assuming
every Builder error has this cause. No runtime workaround or reduced assertions
are required for this environment correction.

## Level 2: Windows and ADK build

On a supported Windows host with legitimate local ADK/WinPE inputs and the
installed DISM helper, normal builds run unelevated. Helper installation and
marked native storage tests have their own administrator requirements:
assemble the real WIM, validate every CAB before servicing, query the mounted
image for every installed mandatory package, validate offline PowerShell files,
exercise mount/unmount and
failure cleanup, inspect the final image, verify provenance/SHA-256, and check
for abandoned mounts. Never publish Microsoft-derived test artifacts.

The first Windows-side validation recorded this environment. These are its
qualification conditions, not a requirement for that Windows edition on every
host; current build-profile/version requirements remain mandatory:

- Windows 11 Pro for Workstations;
- Windows PowerShell 5.1;
- DISM `10.0.26100.x`;
- Windows ADK `10.1.26100.9457` and its matching WinPE add-on;
- AMD64 and `en-US`; and
- a base `winpe.wim` readable as `Microsoft Windows PE (amd64)`.

That validation also confirmed that `copype.cmd` and `MakeWinPEMedia.cmd` exist
beneath the Windows Preinstallation Environment directory but are not normally
on `PATH`. Qualification resolves them from the ADK root and does not require
the Microsoft ADK shell shortcut.

The first Level 2 staged build completed on 2026-09-03. The guarded integration
harness validated package metadata, serviced all mandatory PowerShell
components, validated the mounted runtime, committed the staged copy, verified
the final WIM and provenance, preserved the source hash, and removed its marked
workspace. The exact evidence and hashes are recorded in
[`qualification/2026-09-03-windows-adk-build.md`](qualification/2026-09-03-windows-adk-build.md).
That build record alone does not establish boot qualification. The same exact
candidate subsequently passed the physical runtime test recorded there.

## Level 3: VM boot and functional qualification

Boot the actual candidate WIM in a disposable UEFI VM. To drive this level
from an unelevated, unattended caller against a fixed Hyper-V VM named
`EVAC-Scout-Qualification` (ISO boot, reset between runs, a log-export virtual
disk, and console screenshot/keyboard input), see the
[qualification VM broker](../broker/VM/README.md); it is independent of the
[DISM/Scout elevation broker](../broker/README.md) used to build the WIM
itself. Host-side VHDX reader checks that need elevation use the separate
[host qualification broker](../broker/Host/README.md). Run the embedded
`src/Qualification/Test-PrimePlatform.ps1` self-test to verify Windows
PowerShell startup/version, Storage and DISM modules/cmdlets, WMI/CIM queries,
core platform-module imports, raw keyboard input, plain-text console rendering,
and TUI state/render initialization. Also verify `wpeinit`, bootstrap,
context/command host, `-NoTui` and automatic shell fallback, keyboard
navigation, fixed-size and colorless display behavior, storage, networking,
logging, and recovery UI. Later imaging releases require a disposable capture, verify,
blank-disk restore, offline verify, and successful restored-Windows boot.

The runtime self-test supports `-NoThrow` for the repo-owned discovery collector.
The default behavior remains fail-closed. Qualification module probes must not
force-reload or remove modules retained by the initialized technician session.
The TUI foundation probe uses the production state factory and plain-text
renderer without clearing the console or consuming keyboard input. Failed checks
include structured error-record and recursive exception diagnostics so a saved
analytics dump preserves actionable source and stack information.
`src/Qualification/Invoke-PrimeDiscoveryQualification.ps1` records failed
qualification, preflight, fresh storage discovery, and offline-Windows discovery as
separate phases so one read-only failure does not conceal independent evidence.
Its schema 2.1 flattens runtime identity, disks, partitions, volume health,
read-only BitLocker assessment, and Windows installations into bounded DTOs.
Collector failures carry structured PowerShell error and recursive exception
diagnostics. It writes evidence only when the
technician supplies a path mapped to the fresh external-disk inventory.

Startup initializes the central time provider before ordinary logging. Runtime
qualification and analytics record pre/post local and UTC snapshots, timezone,
offset, DST, RTC interpretation, synchronization mechanism/result, source,
confidence, trust, and any correction delta. One unambiguous offline Windows
SYSTEM hive may provide timezone, bias, DST and RTC context through a temporary
read-only query; the offline installation is never changed. That information
is diagnostic only: startup does not apply its timezone and never derives an
absolute clock correction from it. Without an authoritative source the runtime
preserves the current clock, reports `FirmwareOrRuntimeClock` / `Unvalidated`,
sets `TimestampsTrusted` to false, and continues with a persistent warning.
See [Time correctness](time-correctness.md).

Driver qualification records three independent provider surfaces: installed
packages from PowerShell DISM or `dism.exe /Online /Get-Drivers`, detected or
loaded devices from PnP/CIM, and runtime INF loading through `drvload.exe`.
Absence of `Win32_PnPSignedDriver` is not a provider failure. For NIC recovery,
record likely PCI/PnP hardware IDs, the selected INF hashes and advisory match
result, every inspected offline Windows installation, ranked Driver Store
matches, the confirmed load, PnP rediscovery, WinPE network initialization,
optional wireless association (never the credential), DHCP, fresh adapter/IP
inventory, explicit DNS/connectivity tests, and the subsequent Time confidence
state. No OEM package is bundled or downloaded. Exact hardware-ID, multiple
match/installation, malformed or inaccessible INF, no-match/external fallback,
wired, and wireless paths are covered under both supported PowerShell hosts.

The stock ADK WinPE platform does not support general wireless networking. A
loaded wireless NIC is therefore reported separately from WLAN association
capability. The technician workflow attempts SSID discovery and credential
entry only when the runtime actually exposes a working WLAN command surface;
otherwise it preserves wired recovery and records the limitation instead of
collecting credentials or pretending DHCP can follow an association.

Structured physical results can be compared with
`Compare-PrimeQualificationEvidence` from
`src/Qualification/Prime.QualificationComparison.psd1`. The report separates
capabilities added/removed/changed, warnings, provider changes, thresholded
timing regressions, safety-state regressions and timestamp-trust changes. It
accepts discovery or analytics JSON paths and does not modify either input.

## Level 4: physical qualification

Exercise representative UEFI/GPT hardware, NVMe, SATA, USB repositories,
Ethernet, BitLocker, and different-size disks. Ventoy compatibility is claimed
only after that exact release WIM boots through Ventoy.

Real disk and boot tests require marked disposable isolated infrastructure.
Tests must never infer Disk 0 or a drive-letter target. Failures, environment,
qualification evidence, and unrun levels belong in release notes.

The 2026-09-05 disposable-laptop pass proved that the exact corrected WIM booted
through Ventoy, then exposed launcher/session defects before storage discovery
could complete. That result and the corrective qualification boundary are
recorded in
[`qualification/2026-09-05-discovery-only-laptop.md`](qualification/2026-09-05-discovery-only-laptop.md).
The follow-up 2026-09-06 pass completed runtime and Windows-source discovery,
then exposed a stale bootstrap storage snapshot when a second USB disk appeared
later. See
[`qualification/2026-09-06-physical-discovery.md`](qualification/2026-09-06-physical-discovery.md).
Those early runs did not qualify capture. The 2026-10-11 physical Windows volume
capture subsequently completed and its published WIM passed an independent full
checksum audit. See [physical capture audit](qualification/2026-10-11-physical-capture.md).
The newer CaptureReady runtime passed artifact and disposable VM qualification;
its exact-build physical hardware run was not recorded at that checkpoint.
Later operator reports establish whole-disk uncompressed restore with Windows
boot/sign-in (November 25) and successful Maximum-compression capture/restore
(reported November 29); these do not retroactively qualify the older artifacts.
See the [operator update](qualification/2026-11-29-operator-status.md). See [CaptureReady qualification](qualification/2026-10-11-capture-ready.md).

The initial guarded GPT layout executor passed one host-side Windows PowerShell
5.1 run against a separately marked disposable VHDX. The retained result,
including the automatic-MSR issue found by the first attempt and its bounded
correction, is recorded in
[`qualification/2026-09-04-layout-vhd-integration.md`](qualification/2026-09-04-layout-vhd-integration.md).
This is storage integration evidence, not WinPE or boot qualification.

The first physical Ventoy boot and embedded runtime self-test passed for the
candidate recorded in
[`qualification/2026-09-03-windows-adk-build.md`](qualification/2026-09-03-windows-adk-build.md).
This is bounded evidence for one machine, not representative Level 4 hardware
coverage.
# Analytics schema 2.0 and interactive time qualification

Analytics JSON now wraps the original evidence in `Document` and stores repeated
objects in `SharedObjects`. A sole `$ref` object names a shared-object key.
`Expand-PrimeAnalyticsEvidence` restores the original evidence; qualification
comparison expands schema 2.0 automatically and still accepts older evidence.
The formatted text contains the same reference map. Standalone discovery files
retain their existing schema. Validate both expansion equivalence and reduced
serialized size before consuming a new analytics format.

On the next physical boot, exercise the Time & Date menu, cancellation and
exact confirmation, timezone provenance, and synchronization feedback. Check
that opening Dump Analytics immediately accepts destination input, Enter selects
the sole discovered destination, Manual Path immediately prompts for input, and
the last manual path remains available during the same TUI session.

## Run new tests under Windows PowerShell 5.1

CI and most local runs use PowerShell 7, but WinPE runs Windows PowerShell 5.1, where strict mode differs: for example a one-element result from an `if` or `switch` expression is a scalar with no `.Count`. Before a build, run changed test files under 5.1 as well (Pester 6.1.0 is installed for it) and check the container results (`FailedContainersCount`), not only the failed-test count. The 2026-10-20 wipe-and-restore qualification found such a defect that only the 5.1 run reproduced.
