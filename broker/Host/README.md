# EVAC host qualification broker

Host-side qualification of the VHDX restore reader needs administrator rights
(read-only virtual-disk attachment), which otherwise means a UAC prompt on every
run. This broker removes that prompt for **one fixed test and nothing else**.

**Restores never run here.** The restore runs inside WinPE, where it already has
the privileges it needs. This broker cannot restore, run a caller's script, or
open a physical disk.

It is a sibling of the [DISM broker](../README.md) and the
[qualification VM broker](../VM/README.md): separate ProgramData root
(`C:\ProgramData\EvacHostQualification`), separate scheduled task
(`EVAC Host Qualification Broker`), separate queue. The DISM broker's
ten-operation allowlist is unchanged.

## What it runs

One operation, `Test-VhdxReader`. A request is `{Id, Operation, CreatedAt}` and
nothing else; any other property (a script, path, image or disk) is rejected.
The broker, as SYSTEM:

1. Verifies every file in its own `Payload` folder against a SHA-256 manifest
   written by the installer.
2. Starts the payload in a child Windows PowerShell with a 5-minute limit.
3. The payload creates a small disposable VHDX under the broker's `Work`
   folder, attaches it read-only through the restore reader, checks the
   geometry and a full-sector read, checks the source was not written, hashes
   unchanged and released, then deletes the fixture.
4. Writes a result JSON (`TouchedPhysicalDisk` is always `false`).

## Access control

| Folder | Technician |
| --- | --- |
| `Queue` | write (drop a request) |
| `Results`, `Logs`, `Client`, root | read only |
| `Processing`, `Work`, `Payload` | no access |

Only SYSTEM and Administrators can change the payload, so an unelevated
process cannot alter what SYSTEM executes. Replays, stale or future-dated
requests and requests with a mismatched file name are refused.

## Install (one time, elevated)

```powershell
.\broker\Host\Install-EvacHostQualificationBroker.ps1
```

Re-run after any change to the payload or the C# sources it compiles (it
redeploys them and rewrites the manifest). `-TechnicianAccount DOMAIN\User`
grants a different account; `-Uninstall` unregisters the task and retains broker files and queued requests.

## Use (unelevated)

```powershell
& 'C:\ProgramData\EvacHostQualification\Client\Invoke-ElevatedHostQualification.ps1'
```

Exits non-zero and prints the failing checks if any check fails.

## Not covered

This qualifies the read-only reader against a fixture. It is not WinPE write
or boot qualification and does not replace a selected, confirmed physical-disk
test.

## Secure provisioning

Run the installer in elevated Windows PowerShell 5.1. New directories receive
protected Administrators/SYSTEM ownership and ACLs at creation. Existing trees
must already be trusted; user-owned entries, untrusted write/ACL rights, reparse
points and hard-linked files are refused without repairing them in place.
Directory handles prevent path replacement during validation/deployment, and the
running broker retains guards for its trusted paths. Queue contents are caller
controlled and are never traversed by setup/security validation.

Privileged scripts are deployed as fresh files with explicit owner/DACLs and
atomic replacement, rather than overwriting a potentially caller-controlled
file. Updates disable the existing task, refuse a running test, and leave the
task disabled if deployment fails. Payload cleanup validates and deletes only
ordinary files; it does not recursively traverse subdirectories. Uninstall
removes the task but intentionally retains files and requests for separately
reviewed cleanup. No unsafe pre-existing tree is silently adopted.

Claimed requests reject links and existing writers before any ACL changes, and
are parsed under read-only file custody. Each filename is attempted once per
queue drain, so locked or replayed requests cannot cause an endless retry loop.

Provisioning regressions exercise ACL decisions, refusal of a pre-created
caller-owned script without touching its data/security, directory rename
blocking, and simulated root/nested junctions before descent.

Windows qualification on 2026-12-01 passed an upgrade from broker 1.0.0, repeat
installation of 1.0.1, unelevated access checks, the SYSTEM reader fixture (all
eight checks), extra-property rejection and replay handling. Failed setup was
also observed to leave the task disabled. The installer uses NullString.Value
for File.Replace's optional backup path to avoid Windows PowerShell 5.1 treating
null as an invalid empty path. Clean first-time installation remains a gate;
WinPE destination writes and Windows boot remain separate qualification.
