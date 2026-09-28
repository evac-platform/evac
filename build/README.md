# Build layer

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
