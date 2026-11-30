# EVAC Builder 1.1.4

Prerequisite download/install buttons are shown only while the ADK or WinPE
add-on is missing; helper setup is shown only while the helper is missing.
Once all prerequisites are ready, their setup button row disappears.

Builder checks for stable EVAC Builder releases on GitHub when its window opens.
Use **Check for updates** to retry manually. A newer release enables **Install
update**; confirmation starts a background download and SHA-256 verification
against GitHub's asset digest. Builder then closes and opens the normal Windows
Installer upgrade UI, including administrator consent. Updates cannot be started
during a build. An unavailable network or GitHub API leaves Builder usable.

Only published stable `builder-v<version>` releases with the expected official
x64 MSI and a GitHub SHA-256 digest are eligible. Other product releases,
prereleases, drafts and older versions are ignored. Downloaded installers are
stored in the current user's local application data under `EVAC/BuilderUpdates`.

You can also download and run `EVAC-Builder-1.1.4-x64.msi` yourself. Windows
Installer recognizes earlier Builder versions and upgrades the existing product.
Custom install folders are discovered through the previous installation's root
component. Passing an explicit new install folder still overrides that choice.
Running the same version opens maintenance/repair; installing an older version
is blocked. Close Builder before upgrading manually. Build outputs and the
separate elevation helper remain in place.

Builder 1.1.3 and earlier do not have the in-app update buttons; install this MSI
manually once to gain them. The MSI remains unsigned. The Windows ADK and WinPE
add-on are installed separately from Microsoft; they are never included here.
The portable browser bundle and other requirements remain as documented for
[Builder 1.1.0](builder-v1.1.0.md).
