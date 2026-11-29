# EVAC Builder 1.1.0 (installer)

EVAC Builder is a Windows installer that builds EVAC Scout recovery media on your
own PC. It does not contain a finished recovery image: Microsoft's WinPE files
can't be redistributed, so you build your own with the Windows ADK you install
from Microsoft.

## What you get

- A **Start Menu > EVAC > EVAC Builder** window that checks for the Windows ADK
  and the Windows PE add-on, sends you to Microsoft's page for both, then builds a
  WIM and optionally a bootable ISO.
- An optional **portable browser** for the recovery environment, included in the
  installer with its license and notice files (see
  `bundles\BUNDLED-BROWSER-NOTICE.txt` after install).
- Optional experimental **wireless support**, prepared on your PC from your own
  Windows files; it is never shipped.
- An optional step that copies the finished ISO onto a USB stick you have already
  formatted FAT32. Nothing is formatted or erased.

## Requirements

- Windows 10 or 11, 64-bit, with Windows PowerShell 5.1.
- The Windows ADK and the Windows PE add-on for the ADK, installed from Microsoft
  in the default folder. A custom ADK folder is detected but is not yet supported
  for builds.
- Several GB of free disk space for a build (the build checks this first).
- Administrator approval once, to install the EVAC build helper (a small
  allowlisted background task that performs the disk-image steps that need
  administrator rights).

## Install and uninstall

Run the MSI and follow the dialogs. It installs to `C:\Program Files\EVAC` and
creates `C:\ProgramData\EVAC` for work files. Uninstall from Settings > Apps. The
build helper is separate; remove it with
`broker\Install-EvacScoutElevationBroker.ps1 -Uninstall` from an elevated
PowerShell if you no longer want it.

## Known limits

- The installer is **not code-signed**, so Windows SmartScreen may warn the first
  time you run it. Compare its SHA-256 with the value published with the release.
- Only the Windows ADK in its default location works for builds.
- Recovery media built this way is tested on the maintainer's hardware and
  virtual machines only; this is not a claim of universal hardware compatibility.
  Test any recovery media before you depend on it.
- Wireless support is experimental and not yet working on the maintainer's tests.

## Licensing

EVAC is licensed GPL-3.0-or-later (see `LICENSE`). The bundled browser, the
Windows ADK and the Windows PE add-on are separate works under their own terms.
