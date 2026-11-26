# Build layer

## Recorded candidate -- surveyed 2026-10-28

The latest recorded candidate is `WinPE-Recovery-OverwriteRestore-20261020-r3`,
built from clean source `12dd4fd`. It passed all 18 artifact checks and booted as
an ISO in the disposable Generation 2 qualification VM, where both overwrite
restore modes passed native integration. The restored source was a synthetic
WinPE fixture; this does not qualify restored Windows boot. See the
[qualification record](../docs/qualification/2026-10-20-restore-overwrite-vm.md)
and [roadmap](../docs/roadmap.md) for remaining gates.

Current source also includes the read-only
[machine capture assessment](../docs/machine-recovery.md), added 2026-10-28.
It is not present in the recorded October 20 media. No machine-backup or
machine-restore executor is included or qualified by that artifact record.
The subsequent `storage.gpt-layout` metadata query is also source-only pending
native disposable-VM qualification; see
[GPT inspection](../docs/gpt-layout-inspection.md).
`machine.capture.prepare` adds source/GPT/repository binding and aggregate
capacity checks in current source, without creating staging or enabling capture.
It is also absent from the recorded October 20 media.

After replacement artifact verification and boot testing, keep the current build
plus exactly one previous fallback. Retain local WIM/ISO and checksum/provenance
sidecars under ignored `dist/`. Desktop and Ventoy receive only ISOs, without
checksum sidecars; compare each copy's hash with `dist/`. Verify USB identity and
the replacement hash before cleaning older builds, preserving captures,
analytics, qualification records and other rescue tools. Test only the latest
build; disconnected USB delivery/cleanup remains pending reconnection.

## Assembly surface

Windows-only image assembly belongs here. The current build surface includes a
read-only plan, a guarded staged-WIM executor, read-only preflight and artifact
verification scripts, and an opt-in integration harness. Every entry requires
an explicit user-supplied source or output path; no repository `boot.wim` is
selected automatically. Confirmed builds additionally resolve the versioned
AMD64 profile in `profiles/` against an explicit local WinPE optional-component
root. `Recovery.BuildPlanning` owns profiles and immutable plans,
`Recovery.ImageBuild` executes a confirmed plan, and
`Recovery.BuildElevationBroker` is their shared client for the
[Codex WinPE elevation broker](../broker/README.md), which performs every
DISM operation as SYSTEM so none of this needs an elevated session. See
[`docs/build.md`](../docs/build.md).

The build commands run from an ordinary, unelevated Windows PowerShell 5.1
session once the [Codex WinPE elevation broker](../broker/README.md) is
installed (`broker/Install-CodexWinPEElevationBroker.ps1`, elevated, one time
per build host) — see [`docs/build.md`](../docs/build.md#the-winpe-elevation-broker).
`Recovery.BuildElevationBroker.psm1` is the shared client every other
`build/*.psm1` module uses for mounting, servicing, and inspecting WIMs, so
there is no per-build UAC prompt. The build commands resolve `copype.cmd`,
`MakeWinPEMedia.cmd`, the base WinPE WIM, and the optional-component tree
directly beneath the configured or canonical ADK root. The tools do not need
to be on `PATH`, and the Microsoft Deployment and Imaging Tools Environment
shortcut is not required.

The required AMD64 profile always includes WMI, NetFX, Scripting, PowerShell,
DismCmdlets, and StorageWMI plus matching language packages. This is an
enforced platform invariant, not an optional-component preference.

`Invoke-RecoveryBuild.ps1 -IncludeIso` optionally wraps the committed staged
WIM in bootable ADK media and atomically publishes the requested ISO after the
primary WIM, provenance, and checksum. ISO generation uses only the resolved
local ADK and the candidate's own EFI boot files; it remains explicit and
opt-in.

The optional Chromium package can include the project's experimental PDH
unavailable-counter adapter. Build it with
`tools/Build-RecoveryChromiumPdhFallback.ps1` and an explicitly supplied, pinned
Windows Zig compiler, then pass its output directory as `-PdhFallbackRoot` to
`tools/Prepare-RecoveryChromium.ps1`. No compiler is downloaded by either tool;
no native compiler or Windows DLL is bundled. The resulting package includes
the adapter's own source and license notice and participates in normal payload
hashes. See [compatibility preparation](../src/Browser/Compatibility/README.md).
