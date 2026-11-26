# EVAC qualification VM broker

Hyper-V VM control (`Start-VM`, `Stop-VM`, changing the boot ISO, attaching a
disk) and reading the guest's console normally require an elevated session or
membership in **Hyper-V Administrators**, and WMI access to `Msvm_Keyboard`
and the thumbnail-image method can additionally be restricted by UAC
filtering even for a member of that group. This broker removes the per-call
prompt for automated qualification runs. It is a small, allowlisted service
that runs as SYSTEM via an on-demand scheduled task and performs a fixed set
of Hyper-V and WMI operations against **one fixed virtual machine**,
`EVAC-Scout-Qualification`, on behalf of an unelevated caller, communicating
through a filesystem queue that only SYSTEM and Administrators can see once a
request is claimed.

This broker is entirely independent of the sibling
[DISM/Scout elevation broker](../README.md) one directory up: separate
`C:\ProgramData\EvacQualificationVM` root, separate scheduled task, separate
queue. Install both if you build images and qualify them in the same VM;
either can be installed or uninstalled without touching the other.

## Prerequisites

Current retained results include the
[October 20 capture/restore rehearsal](../../docs/qualification/2026-10-20-vm-capture-restore-rehearsal.md)
and [overwrite restore qualification](../../docs/qualification/2026-10-20-restore-overwrite-vm.md).
Both used broker-owned disposable VM storage and synthetic WinPE content.
Neither proves restored real Windows boot. The Windows-Test2 rehearsal was
limited by host capacity, and this broker cannot attach a physical drive; the
[roadmap](../../docs/roadmap.md) retains genuine Windows boot and physical
overwrite testing as outstanding gates. These records do not authorize new
disk mutations or expand the broker allowlist.

- The Hyper-V role must already be installed on this host.
- A virtual machine named exactly `EVAC-Scout-Qualification` must already exist,
  provisioned out of band (Hyper-V Manager or your own script), with:
  - Exactly one DVD drive (any controller/location; the broker discovers it).
    `Set-VMDvdDrive`/`Set-VMFirmware` fail closed if there isn't exactly one.
  - Generation 2 recommended, so the ISO's own UEFI WinPE boot path is
    exercised the same way real hardware boots it.
  - `Set-VM -Name EVAC-Scout-Qualification -CheckpointType Standard` if you intend
    to use `Checkpoint-VM`/`Restore-VMSnapshot`: WinPE has no VSS writer, so
    a production checkpoint attempt against it fails.
- Nothing about the VM's name is client-supplied anywhere in this broker.
  Every Hyper-V and WMI call in `Invoke-EvacQualificationVMBroker.ps1` is
  hardcoded to `EVAC-Scout-Qualification`; a request cannot target another VM.

## Install (one time, elevated)

```powershell
.\broker\VM\Install-EvacQualificationVMBroker.ps1
```

Run this once, from an elevated Windows PowerShell 5.1 session, on the
Hyper-V host. It is idempotent — re-run it any time this directory's scripts
change, to redeploy them and refresh the scheduled task. It defaults to
granting broker access to the current interactive user; pass
`-TechnicianAccount DOMAIN\User` to grant a different account.

To remove it: `.\broker\VM\Install-EvacQualificationVMBroker.ps1 -Uninstall`.
This deletes the broker's own directory (queued/completed requests, log
disks, exported logs) but never touches the `EVAC-Scout-Qualification` VM itself.

After installation, every qualification run drives the VM from an ordinary,
unelevated PowerShell 5.1 session with no further prompts, using
`broker\VM\Client\Invoke-ElevatedQualificationVM.ps1`.

## What it will and will not do

Every operation below is fixed and validated server-side, not just by the
client. There is no operation that accepts a VM name, a controller/location,
an arbitrary host path, or a raw WMI method call from the caller.

| Operation | Purpose | Mutates? |
| --- | --- | --- |
| `Get-VM` | State, uptime, memory, heartbeat | No |
| `Get-VMDvdDrive` | List the DVD drive(s) | No |
| `Get-VMHardDiskDrive` | List attached hard disk drives | No |
| `Get-VMFirmware` | Boot order, Secure Boot state | No |
| `Get-QualificationLogDisk` | Inspect the pre-provisioned log VHDX at fixed SCSI 0:2 | No |
| `Export-QualificationLogFiles` | With the VM off, temporarily detach SCSI 0:2, mount it read-only, export bounded analytics files, then restore it | Transient disk attachment state; restored in `finally` |
| `Set-VMDvdDrive` | Point the (single, existing) DVD drive at an allowlisted `.iso` | DVD drive only; requires the VM Off |
| `Set-VMFirmware` | Force the DVD drive first in boot order | Firmware only; requires the VM Off |
| `Start-VM` | Boot the VM | Requires the VM Off |
| `Start-VMFromDvd` | Boot the VM from the allowlisted attached ISO and send Space during UEFI's CD prompt | Requires the VM Off |
| `Stop-VM` | Force turn-off, regardless of guest state | VM power state |
| `Restart-VM` | Force restart | Requires the VM Running |
| `New-VHD` | Create a dynamic `*.vhdx` under this broker's own `LogDisks` folder | Creates one file |
| `Add-VMHardDiskDrive` | Attach a broker-owned VHD to SCSI controller 0 | Requires the VM Off |
| `Remove-VMHardDiskDrive` | Detach a broker-owned VHD (file is kept) | Requires the VM Off |
| `Remove-LogDiskFile` | Delete a detached, dismounted broker-owned VHD file | Deletes one file |
| `Mount-VHD` | Mount a detached broker-owned VHD **read-only** on the host | Host mount state only |
| `Dismount-VHD` | Dismount it | Host mount state only |
| `Get-MountedVhdVolume` | Drive letter/filesystem/free space of a mounted log disk | No |
| `Get-VhdLogListing` | Recursive directory listing (bounded to 2000 entries) under a mounted volume | No |
| `Get-VhdLogContent` | Read one explicit file (≤10 MiB) as Base64 + SHA-256 | No |
| `Copy-VhdLogFile` | Copy one explicit file (≤32 MiB) into this broker's technician-readable `ExportedLogs\<RequestId>` folder | Writes one file there |
| `Checkpoint-VM` | Create a named checkpoint | Creates a checkpoint |
| `Get-VMSnapshot` | List checkpoints | No |
| `Restore-VMSnapshot` | Restore a named checkpoint | Requires the VM Off |
| `Get-VMConsoleScreenshot` | Live console thumbnail as inline Base64 PNG | No |
| `Send-VMKeyboardText` | Type ≤500 printable-ASCII characters into the console | Guest input only |
| `Send-VMKeyboardKey` | Press one key from a fixed allowlist (arrows, Enter, Esc, Tab, F1–F10, …) | Guest input only |
| `Send-VMCtrlAltDel` | Send Ctrl+Alt+Del | Guest input only |

Writable/readable paths are restricted the same way as the sibling broker:
`.iso` sources must live under this repository or the two integration-test
roots; `*.vhdx` log disks must be bare filenames (no path separators) that
resolve under this broker's own `LogDisks` folder; every path is re-validated
immediately before use and rejected if any part of it is a reparse point or
junction. `Get-VhdLogListing`/`Get-VhdLogContent`/`Copy-VhdLogFile` resolve
their `RelativePath` against the mounted volume's own root and reject `..`
segments, absolute paths, and alternate data streams, so a mounted log disk
cannot be used to read anywhere else on the host.

## Console screenshot and keyboard input

For ISO qualification, use `Set-VMDvdDrive`, `Set-VMFirmware`, then
`Start-VMFromDvd`. A plain `Start-VM` with no key at the DVD prompt can fall
through to the restored WinPE fixture on an attached VHDX, even with DVD first
in firmware. A bare `X:\Windows\System32>` prompt does not establish which
image booted. Run `wpeutil UpdateBootInfo`, then query `PEBootType` under
`HKLM\SYSTEM\CurrentControlSet\Control` from the guest command prompt.
The ISO reports `Ramdisk:OpticalDrive`. Do not rely on plain `bcdedit /enum`:
in the ISO session it can display a BCD store from an attached fixture disk.
The fixture also contains `X:\canary.txt` from the October 20 rehearsal and
its PowerShell can fail with a side-by-side error. Do not attribute that error
to the attached ISO without verifying the running boot source. Microsoft
documents the registry values in
[Wpeutil UpdateBootInfo](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/wpeutil-command-line-options#updatebootinfo).
See the
[November 25 investigation](../../docs/qualification/2026-11-25-r2-boot-investigation.md).

`Get-VMConsoleScreenshot`, `Send-VMKeyboardText`, `Send-VMKeyboardKey`, and
`Send-VMCtrlAltDel` exist so a caller with no interactive desktop session —
no VMConnect window, no RDP — can still see and drive the WinPE TUI during an
unattended qualification run, by way of the same `root\virtualization\v2` WMI
classes VMConnect itself uses (`Msvm_VirtualSystemManagementService.
GetVirtualSystemThumbnailImage`, `Msvm_Keyboard.TypeText`/`TypeKey`/
`TypeCtrlAltDel`). If your caller already has a real VMConnect session, it
can just use that instead; these operations are a scriptable fallback, not a
replacement.

Two real limitations carry over from the underlying WMI methods themselves,
not from this broker:

- Keystrokes sent this way are only visible on the console in **Basic
  Session Mode**; a VMConnect window already open in Enhanced Session Mode
  will not show them (Enhanced Session Mode uses RDP, not the synthetic
  keyboard device these methods drive).
- `Send-VMKeyboardText` is ASCII-only, per `TypeText`'s own documented
  limitation; use `Send-VMKeyboardKey` for non-ASCII keys (arrows, function
  keys, Enter, Escape, and so on).

## How it works

Identical mechanics to the [sibling DISM broker](../README.md): the client
writes a request JSON file into the queue, starts the scheduled task, and
polls for a matching result file; the scheduled task runs the broker as
SYSTEM, claims the oldest queued request into a SYSTEM/Administrators-only
`Processing` directory, validates it against the fixed allowlist above, runs
the one corresponding operation, and writes a result JSON file
(`Success`/`ExitCode`/`Output`/`Data`/`Error`) to `Results`. A failed result
raises a PowerShell error with the broker's message attached, so callers can
`try`/`catch` it like any other command.

## Directory ACLs

| Path | SYSTEM / Administrators | Technician account |
| --- | --- | --- |
| Broker root, `Client`, `Results`, `Logs`, `ExportedLogs`, `LogDisks` | Full control | Read & execute only |
| `Queue` | Full control | Modify (drop a request) |
| `Processing` | Full control | No access |

The scheduled task has a separate DACL: SYSTEM and Administrators retain full
control, while the technician receives read/execute permission so the
unelevated client can start the on-demand broker after queuing a request.

A claimed request is additionally re-ACL'd to SYSTEM/Administrators-only the
moment the broker picks it up. The technician can read a completed
`ExportedLogs` export or console screenshot result, but cannot write into
`LogDisks` directly or read another in-flight request before it completes.
Exported logs are retained until explicitly removed outside the broker; queue
maintenance does not delete qualification evidence.

## Updating the broker

Edit the scripts in this directory (never the deployed copies under
`C:\ProgramData\EvacQualificationVM` directly — they get overwritten on the
next install) and re-run the installer. The scheduled task definition and
both scripts are replaced in place; queued/completed requests, log disks, and
exported logs are untouched.
