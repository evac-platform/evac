# Unified EVAC setup

`installer/Build-EvacSetup.ps1` wraps a clean-tree Builder MSI and project-owned
setup scripts in a Windows x64 executable compiled with the installed .NET
Framework compiler. The launcher uses an explicit `asInvoker` manifest so the
initial UI identifies the original Windows user before requesting administrator
consent. Its embedded ZIP contains the MSI, setup engine/UI, existing ADK setup
module and EVAC license. Microsoft bootstrapper files and licenses are downloaded
at runtime and are not distributed in the payload.

The initial UI defaults the independent ADK/WinPE and helper checkboxes to true.
It requires EVAC license acceptance, prepares missing ADK downloads if selected,
then presents the actual Microsoft license before any system installation.
Deselection skips that component. Readiness checks skip the matching supported
ADK/WinPE version. A different registered version triggers an explicit replacement
decision; both replacement downloads are prepared/verified before removal.
Declining preserves the existing prerequisites and continues Builder-only setup.

After consent, the launcher elevates itself and re-extracts its embedded payload
into a unique folder under Program Files with an Administrators/SYSTEM-only DACL.
The elevated worker runs project-owned code from this protected payload, not
from the user's writable download cache. ADK setup revalidates the pinned hashes
and signatures while holding a read lease. MSI installation waits for ADK to
finish, and helper registration waits for the MSI. A failed step prevents later
steps; completed external components are not silently uninstalled on failure.

The helper receives the original user's full Windows account name. MSI updates
preserve the existing install location using the root component registration.
Logs and component choices remain in the user's local application data under
`EVAC/SetupSessions`. Elevated payload staging is retained under `Program Files/EVAC Setup`
for troubleshooting. The UI reads atomic progress snapshots and displays the
current stage and elapsed time with a marquee bar; it does not invent percentages.

The raw MSI installs Builder alone and has no prerequisite launch action.
This avoids running nested MSI installations. Microsoft recommends sequential
setup applications in [Windows Installer best practices](https://learn.microsoft.com/en-us/windows/win32/msi/windows-installer-best-practices).
The setup EXE introduces no external dependencies or redistributed Microsoft
ADK payloads. The existing .NET Framework, PowerShell and MSI toolchain are used.

The 1.2.6 candidate's finish-page Open Builder action targets the installed
`EVAC-Builder.exe` Windows launcher rather than starting PowerShell directly.
It runs as the original user and keeps administrator consent limited to the
existing installation/activation actions.

The original Builder prerequisite repair flow remains available, while unified
setup is the normal first-install and update entry point. The updater verifies
the exact official setup URL and GitHub SHA-256 digest before starting it.
