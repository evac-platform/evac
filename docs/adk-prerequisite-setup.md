# Microsoft ADK prerequisite setup

The unified setup EXE includes a checked-by-default ADK/WinPE option in its
initial component choices. Its own window prepares and installs prerequisites
before Builder, and shows live stages and elapsed time throughout. See
[unified setup](unified-setup.md). The raw MSI has no after-install handoff.
Prerequisite repair remains available through **Set up ADK and WinPE** in Builder.
It downloads only the required Microsoft bootstrapper files, validates SHA-256
and Authenticode, and extracts their original license terms. No installation
starts while downloading or displaying the license.

Both pinned bootstrapper files contain the same `eula.rtf`. Setup displays
that complete, unmodified RTF with an unchecked acceptance checkbox. Only an
explicit **Accept and install** action launches the elevated installation worker
with `-LicensesAccepted`. Windows UAC consent is still required. Declining
either prompt leaves the prerequisites unchanged. Build/update actions are
disabled during setup.

The worker validates the packages again under a read lease, then runs ADK with
`/features OptionId.DeploymentTools` and WinPE with
`/features OptionId.WindowsPreinstallationEnvironment`, using `/quiet`,
`/norestart`, `/ceip off` and the discovered ADK install path. It waits for each
installer, stops on errors or cancellation, reports exit 3010 as requiring a
manual restart, and checks prerequisite readiness again at completion. Logs
and downloaded setup files remain under the user's local application data in
`EVAC/SetupSessions/<session>` for unified setup, or `EVAC/AdkSetup/<session>`
for Builder's prerequisite repair flow.

## Package provenance

Microsoft's [ADK download page](https://learn.microsoft.com/en-us/windows-hardware/get-started/adk-install)
links ADK and WinPE 10.1.26100.9457 through fwlinks 2289980 and 2289981.
The catalog pins the resolved `download.microsoft.com` URLs and bootstrapper
hashes verified on 2026-11-30, along with their valid Microsoft Corporation
Authenticode signatures. The files remain separate Microsoft software under
their own terms. EVAC distributes neither the bootstrapper files nor extracted
license text or payloads.

| Package | SHA-256 |
| --- | --- |
| adksetup.exe | `ac6a930fdb5c2980ba5fefe606d47edaafcf5f647b4337411500d158ea77300f` |
| adkwinpesetup.exe | `d4de67acc83de253ccc941dd0590808d83726bdd8ea768a374a7beaff7949d6a` |

The license is obtained from the bootstrapper's embedded UX cabinet with the
Windows `expand.exe` utility. Catalog offsets and cabinet entry `u5` apply only
to those exact hash-pinned files. The extracted license must have SHA-256
`3c0c45033614cd4882ff0195ca7f77c8077f2f4917806ada519855f7f87da595`.
A changed download, invalid signature or unexpected license stops setup before
acceptance or execution. Updating the catalog requires verifying the new
Microsoft files and extraction metadata together.

Microsoft documents component-specific installation in
[Install the ADK offline](https://learn.microsoft.com/en-us/windows-hardware/get-started/adk-offline-install)
and [ADKSetup command-line syntax](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-8.1-and-8/dn621910(v=win.10)).
The current signed bootstrapper help also describes `/norestart`. Automatic
setup targets the pinned 10.1.26100.9457 version. When registered ADK/WinPE
bundles differ, setup asks whether to remove them and install the supported
version. Replacement downloads are verified before removing anything; cached
uninstallers must have valid Microsoft signatures. Declining preserves the
existing ADK and permits Builder-only setup. Failures/restart requirements stop
later steps. The downloaded-installer fallback remains available.
