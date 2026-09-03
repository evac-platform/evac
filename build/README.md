# Build layer

Windows-only image assembly belongs here. The current build surface includes a
read-only plan, a guarded staged-WIM executor, read-only preflight and artifact
verification scripts, and an opt-in integration harness. Every entry requires
an explicit user-supplied source or output path; no repository `boot.wim` is
selected automatically. Confirmed builds additionally resolve the versioned
AMD64 profile in `profiles/` against an explicit local WinPE optional-component
root. `Recovery.BuildPlanning` owns profiles and immutable plans, while
`Recovery.ImageBuild` executes a confirmed plan. See
[`docs/build.md`](../docs/build.md).

The build commands support a normal elevated Windows PowerShell 5.1 session.
They resolve `copype.cmd`, `MakeWinPEMedia.cmd`, the base WinPE WIM, and the
optional-component tree directly beneath the configured or canonical ADK root.
The tools do not need to be on `PATH`, and the Microsoft Deployment and Imaging
Tools Environment shortcut is not required.

The required AMD64 profile always includes WMI, NetFX, Scripting, PowerShell,
DismCmdlets, and StorageWMI plus matching language packages. This is an
enforced platform invariant, not an optional-component preference.
