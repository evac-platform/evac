# EVAC Builder 1.1.7

Download **EVAC-Builder-Setup-1.1.7-x64.exe** for the complete installation.
It replaces 1.1.6, which installed an ADK that its own build check rejected.

- **ADK target updated.** The supported build profile now requires Windows ADK
  and WinPE add-on `10.1.26100.9457`, the version unified setup installs.
  "Review plan" no longer fails with an ADK version mismatch on a fresh install.
  The exact-version requirement is unchanged.
- **Replace a different ADK.** If setup finds an ADK or WinPE add-on of another
  version, it asks whether to uninstall it and install the required version.
  Both replacement downloads are verified before anything is removed. Choosing
  No keeps the current ADK and installs only EVAC; builds then need a matching
  ADK. Setup stops with the log path if removal fails and never restarts Windows.
- **Wireless support.** Ticking the wireless checkbox before wireless support was
  prepared no longer fails with a PowerShell parameter error.

Earlier qualification records were made with ADK 2454. Qualification of images
built with 9457 is in progress. No Microsoft ADK or WinPE files are bundled; the
verified Microsoft setup packages are downloaded on the user's PC. The setup EXE
and MSI remain unsigned. See [ADR 0001](../decisions/0001-supported-winpe-build-profile.md)
and [ADK prerequisite setup](../adk-prerequisite-setup.md).
