# EVAC Scout elevation broker

Windows requires an elevated (Administrator) session for almost every DISM
operation used to build a WinPE recovery image — not just mounting and
servicing a WIM, but also read-only inspection with `Get-WindowsImage`. That
normally means an interactive UAC prompt for every test build.

This broker removes that per-build prompt. It is a small, allowlisted service
that runs as SYSTEM via an on-demand scheduled task and performs a fixed set
of DISM operations on behalf of an unelevated technician session, communicating
through a filesystem queue that only SYSTEM and Administrators can see once a
request is claimed. [`build/Scout.ImageBuild.psm1`](../build/Scout.ImageBuild.psm1)
and the other `build/*.psm1` modules use it for every mount, dismount,
package, and image-inspection operation. See [`docs/build.md`](../docs/build.md)
for how the build layer consumes it.

For booting and driving a built image in a Hyper-V qualification VM, see the
separate [qualification VM broker](VM/README.md) — a sibling broker with its
own queue and scheduled task, scoped to one fixed VM. For running the
host-side VHDX reader qualification without repeated UAC prompts, see the
[host qualification broker](Host/README.md): one fixed fixture test, no
restores and no physical disks.

## Install (one time, elevated)

```powershell
.\broker\Install-EvacScoutElevationBroker.ps1
```

Run this once, from an elevated Windows PowerShell 5.1 session, on the
machine that will run builds. It is idempotent — re-run it any time this
directory's scripts change, to redeploy them and refresh the scheduled task.
It defaults to granting broker access to the current interactive user; pass
`-TechnicianAccount DOMAIN\User` to grant a different account.

To remove it: `.\broker\Install-EvacScoutElevationBroker.ps1 -Uninstall`.

After installation, every build (`build\Invoke-ScoutBuild.ps1`) runs from
an ordinary, unelevated PowerShell 5.1 session with no further prompts.

## A precision tradeoff: WIM version strings

`dism.exe /Get-WimInfo /Index:N` reports a WIM's version as a bare three-part
build number (`10.0.26100`), unlike the PowerShell `Get-WindowsImage` cmdlet,
which also includes the revision/UBR component (`10.0.26100.1`). Build-profile
compatibility checking (`Assert-ScoutBuildProfileImage` in
`build/Scout.BuildPlanning.psm1`) accounts for this and accepts either
shape. Provenance and runtime build identity therefore record the broker's
three-part build number, not the fourth-component revision, for images built
through it.

## What it will and will not do

The broker accepts only ten fixed operations, each with its own strict path
allowlist enforced server-side (not just by the client):
(Besides the source checkout and a few fixed test folders, it accepts one dedicated
folder, `C:\ProgramData\EVAC`, used by the installed EVAC Builder.)

| Operation | Purpose | Mutates? |
| --- | --- | --- |
| `Mount-Wim` | Mount a staged WIM under `Scout.ImageBuild`'s working root | Mounts only |
| `Dismount-Wim-Save` / `Dismount-Wim-Discard` | Commit or discard a mount | Mounted image only |
| `Cleanup-Wim` | `dism /Cleanup-Wim` | Orphaned mount state only |
| `Get-MountedWim` | List currently mounted images | No |
| `Get-WimInfo` | List a WIM's image indexes, or one index's architecture/version/languages with `-Index` | No |
| `Get-Packages` | List packages installed in a mounted image | No |
| `Add-Package` | Install one or more explicit `.cab`/`.msu` files into a mount | Mounted image only |
| `Get-PackageInfo` | Inspect one explicit `.cab`/`.msu` file (`dism /Online /Get-PackageInfo`) | No |
| `Set-ScoutStartnet` | Write this platform's fixed, hardcoded `startnet.cmd` into a mount | One fixed file only |

Writable image and mount paths are restricted to this repository, plus two
integration-test roots (`C:\WinPE-Recovery-Integration`,
`C:\DISM-Readiness-Test`) and `C:\Mount(s)`; readable-only paths additionally
include the ADK installation tree. `Add-Package` and `Get-PackageInfo` only
accept explicit `.cab`/`.msu` file paths, never a directory, so DISM cannot
discover packages beyond what was asked for. Every path is re-validated
immediately before use and rejected if any part of it is a reparse point or
junction. There is no operation to write arbitrary file content anywhere:
`Set-ScoutStartnet`'s content is fixed in the broker's own source, not
supplied by the caller.

See the inline comments in
[`Invoke-EvacScoutElevationBroker.ps1`](Invoke-EvacScoutElevationBroker.ps1) for the
full validation logic.

## How it works

1. [`Client/Invoke-ElevatedScout.ps1`](Client/Invoke-ElevatedScout.ps1) writes
   a request JSON file into `C:\ProgramData\EvacScoutElevation\Queue`, then
   starts the `EVAC Scout Elevation Broker` scheduled task (`Start-ScheduledTask`
   does not itself require elevation for a task the caller has permission to
   start) and polls for a matching result file.
2. The scheduled task runs [`Invoke-EvacScoutElevationBroker.ps1`](Invoke-EvacScoutElevationBroker.ps1)
   as SYSTEM. It claims the oldest queued request into a SYSTEM/Administrators-only
   `Processing` directory (so a second request can queue behind it safely —
   `MultipleInstancesPolicy=Queue` — without two runs racing the same files),
   validates it against the fixed allowlist, runs the one corresponding
   `dism.exe` command, and writes a result JSON file to `Results`.
3. The client reads the matching result, deletes its own temporary file, and
   returns the parsed result object (`Success`, `ExitCode`, `Output`, `Data`)
   to its caller. A non-zero/failed result raises a PowerShell error with the
   full DISM output attached, so callers can `try`/`catch` it like any other
   command.

## Directory ACLs

The installer sets least-privilege, non-inherited ACLs:

| Path | SYSTEM / Administrators | Technician account |
| --- | --- | --- |
| Broker root, `Client`, `Results`, `Logs` | Full control | Read & execute only |
| `Queue` | Full control | Modify (drop a request) |
| `Processing` | Full control | No access |

A claimed request is additionally re-ACL'd to SYSTEM/Administrators-only the
moment the broker picks it up, so the technician can never read or modify a
request that is already running.

## Updating the broker

Version 1.5.2 adds `SuppressWinreShell` (Boolean) to `Set-ScoutStartnet`.
When requested, the existing validated active read/write mount operation
suppresses the fixed copied `Windows/System32/winpeshl.ini` before writing
Scout startnet. No caller filename/content or general servicing command is
accepted. Native Wi-Fi Builder builds require this broker revision; older
installed brokers refuse the option. Updating an installed broker is a separate
administrator operation and was not performed for this source change.

The optional [WinRE source helper](../docs/wlan-support.md) is a fixed MSI
executable. The matching MSI pins its SHA-256 in the packaged servicing worker.
One administrator-approved enrollment installs the worker. The authorized
technician can then request Prepare-WinreWifiSource with no paths or arguments;
the same protected queue rejects any extra fields. No additional service or
scheduled task is created. Checkout-only workers leave this action disabled.

Edit the scripts in this directory (never the deployed copies under
`C:\ProgramData\EvacScoutElevation` directly — they get overwritten on the
next install) and re-run the installer. The scheduled task definition and
both scripts are replaced in place; queued/completed requests are untouched.
