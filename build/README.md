# Build layer

## Current entry points

The 1.2.6 release adds `EVAC-Builder.exe` as the installed Windows
launcher. It starts the existing UI in Windows PowerShell 5.1 without a console,
with no elevation request or change to payload/build process ownership.

EVAC Builder 1.2.8 is the Windows setup/MSI application. Scout scripts 1.3.0
are independently versioned and require Builder 1.2.7 or newer.
See the [release guide](../docs/releases/builder-v1.2.8.md),
[build design](../docs/build.md) and [current roadmap](../docs/roadmap.md).

- `Start-EvacBuilder.ps1`: the existing WinForms Builder shell. It loads shell
  modules from `BuilderRoot`; payload inspection and builds run in separate
  unelevated Windows PowerShell 5.1 processes from the selected `ScriptSetRoot`.
- `New-ScoutBuildPlan.ps1` and `Test-ScoutBuildPrerequisite.ps1`: read-only
  planning and preflight, binding the resolved local WIM, ADK and build profile.
- `Invoke-ScoutBuild.ps1`: confirmed staged-WIM assembly and opt-in ISO output.
- `Test-ScoutBuildArtifact.ps1`: read-only checksum, provenance and payload checks.
- `Scout.BuildElevationBroker.psm1`: client for the [ten fixed DISM operations](../broker/README.md).
  The broker never runs build scripts. Normal image builds need no per-build UAC
  once the helper is installed; setup and script activation still require consent.

Installed Builders select only approved, verified stable Scout release assets.
They retain current/previous downloaded sets and the installed baseline, and
build locally when offline. Source checkouts keep their local scripts. Browser,
wireless and writable data paths come from Builder/data roots, never the selected
script root. ProgramData root/script storage is read/execute for Users; work,
wireless and outputs subfolders retain their intended writable permissions.

## Inputs and outputs

Builds require a supported local ADK/WinPE installation and the pinned
AMD64/en-US profile, including WMI, NetFX, Scripting, PowerShell, DismCmdlets,
StorageWMI and the required language/SecureStartup packages. Tools resolve beneath
the selected ADK root; the Microsoft ADK shell shortcut and modified PATH are
not required. The optional prerequisite installer downloads/verifies Microsoft
bootstrappers and obtains license/administrator consent before installation.
Microsoft inputs and wireless binaries are not bundled or committed.

WIM is primary; ISO is opt-in. Default names use the selected script version:
`EVAC-Scout-<version>.wim` and `.iso`. See [generated output](../docs/generated-output.md).
Assembly checks do not establish that media boots or recovery succeeds.
Exact artifact/boot/hardware records live under `docs/qualification/`.
The October 20 overwrite-restore and later media records remain historical
checkpoints, not the current Builder/source version.

Operators choose output and delivery destinations and verify copied artifacts.
The owner's home-server/Ventoy moving and retention instructions apply only to
that personal testing setup; see [retention and delivery](../docs/roadmap.md#retention-and-delivery).
They are not enforced by the product. Preserve unrelated recovery content.

## Optional browser and wireless packages

Installed packages carry the prepared Chromium bundle, source/license notices
and optional project PDH adapter under `bundles/portable-chromium`. Source
checkouts can prepare their own bundle; the build does not download Chromium.
Wireless packages are prepared from each user's licensed Windows installation.
See [browser preparation](../docs/portable-chromium.md),
[adapter compatibility](../src/Browser/Compatibility/README.md) and
[wireless limits](../docs/wlan-support.md). Hardware Wi-Fi association is still
unqualified; wired recovery remains available.

## Current qualification and future work

The operator's legacy 1.1.7 migration and first scripts 1.2.1.2 activation passed
on the corrected Builder 1.2.4 candidate. All 1,298 Windows unit tests passed.
A second downloaded-set rollback, deliberate interruption/concurrency attacks,
and wider Windows/media qualification remain separate. See
[Builder evidence](../docs/qualification/builder-script-roots.md).

Startup without a console is implemented in the 1.2.6 release. The
older 1.2.4 retains the old startup behavior. This does not replace the
recovery TUI or select a Prime GUI framework. See
[native-launcher qualification](../docs/qualification/2026-12-01-builder-native-launcher.md).
