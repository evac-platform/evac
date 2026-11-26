# Broker and qualification-VM migration (EVAC rename, step 7)

The two installed brokers, their scheduled tasks, their ProgramData roots, the
fixed `startnet.cmd` they write and the fixed qualification VM name were
renamed. **Nothing on this machine changes until you run these steps.** The old
installed brokers keep working for old code, but the renamed build code looks
for the new client path, so builds and VM qualification from this commit onward
need the new brokers.

## What changed

| Item | Before | After |
| --- | --- | --- |
| Elevation broker root | `C:\ProgramData\CodexWinPEElevation` | `C:\ProgramData\EvacScoutElevation` |
| Elevation broker task | `Codex WinPE Elevation Broker` | `EVAC Scout Elevation Broker` |
| Elevation scripts | `Install-CodexWinPEElevationBroker.ps1`, `Invoke-CodexElevationBroker.ps1`, `Client\Invoke-ElevatedWinPE.ps1` | `Install-EvacScoutElevationBroker.ps1`, `Invoke-EvacScoutElevationBroker.ps1`, `Client\Invoke-ElevatedScout.ps1` |
| Startnet operation | `Set-RecoveryStartnet` | `Set-ScoutStartnet` |
| Written `startnet.cmd` launcher | `%SystemDrive%\RecoveryPlatform\launcher\Start-Recovery.ps1` | `%SystemDrive%\EVAC\launcher\Start-Prime.ps1` |
| Client override variable | `RECOVERY_ELEVATION_BROKER_CLIENT` | `EVAC_ELEVATION_BROKER_CLIENT` |
| VM broker root | `C:\ProgramData\CodexQualificationVM` | `C:\ProgramData\EvacQualificationVM` |
| VM broker task | `Codex WinPE Qualification VM Broker` | `EVAC Qualification VM Broker` |
| VM broker scripts | `Install-/Invoke-CodexQualificationVMBroker.ps1` | `Install-/Invoke-EvacQualificationVMBroker.ps1` (client name unchanged) |
| Fixed Hyper-V VM name | `WinPE-Qualification` | `EVAC-Scout-Qualification` |

**Not weakened, not widened.** Every path allowlist is byte-for-byte unchanged:
`C:\Dev\winpe-recovery-platform`, `C:\WinPE-Recovery-Integration`,
`C:\DISM-Readiness-Test`, `C:\Mount(s)` and the ADK read-only tree. The operation
list, request validation, ACL layout and reparse-point checks are unchanged. The
repository checkout directory and the integration directory keep their current
names; they are local paths, not product identities. If you later rename either,
that is a deliberate allowlist edit and needs its own review.

The payload directory in the image (`X:\EVAC`) and launcher name
(`Start-Prime.ps1`) changed together with the broker because the broker writes
that path. Evidence markers on restored volumes (`RecoveryPlatform\restore-
evidence.json`, `deployment-evidence.json`) are user data and are **unchanged**.

## Reinstall (one time)

Use an elevated Windows PowerShell 5.1 session in the repository root. Do not
build or boot-test media between removing the old brokers and installing the new
ones.

1. **Remove the old brokers with their own uninstallers** (the old scripts are no
   longer in the working tree, so extract them from the last commit before the
   rename):

   ```powershell
   $old = Join-Path $env:TEMP 'evac-old-brokers'
   Remove-Item $old -Recurse -Force -ErrorAction SilentlyContinue
   New-Item -ItemType Directory -Path $old | Out-Null
   git archive --format=zip -o "$old\old.zip" 750677f broker
   Expand-Archive "$old\old.zip" -DestinationPath $old
   & "$old\broker\Install-CodexWinPEElevationBroker.ps1" -Uninstall
   & "$old\broker\VM\Install-CodexQualificationVMBroker.ps1" -Uninstall
   ```

   Both uninstallers remove the scheduled task and the deployed scripts. Confirm
   afterwards that no `Codex *` task remains (`Get-ScheduledTask -TaskName 'Codex*'`)
   and that the old ProgramData roots are gone or empty. Leave any unfinished
   mount alone: if `dism /Get-MountedImageInfo` lists a mount, discard it first
   with the old client before uninstalling.

2. **Install the renamed brokers:**

   ```powershell
   .\broker\Install-EvacScoutElevationBroker.ps1
   .\broker\VM\Install-EvacQualificationVMBroker.ps1
   ```

   Pass `-TechnicianAccount DOMAIN\User` only if the account is not the current
   interactive user, exactly as before.

3. **Rename the Hyper-V VM** (it must be powered off; checkpoints are kept):

   ```powershell
   Rename-VM -Name 'WinPE-Qualification' -NewName 'EVAC-Scout-Qualification'
   ```

   The VM broker refuses to act unless exactly one VM has the new name.

4. **Update the environment** if you set the old override variable anywhere
   (profile, scheduled job): rename `RECOVERY_ELEVATION_BROKER_CLIENT` to
   `EVAC_ELEVATION_BROKER_CLIENT`. Most setups never set it.

## Verify (unelevated session)

```powershell
& 'C:\ProgramData\EvacScoutElevation\Client\Invoke-ElevatedScout.ps1' -Operation Get-MountedWim
& 'C:\ProgramData\EvacQualificationVM\Client\Invoke-ElevatedQualificationVM.ps1' -Operation Get-VM
./build/Test-RecoveryBuildPrerequisite.ps1 -SourceWim <your WIM> -ImageIndex 1
```

(The prerequisite script keeps its current name until step 6.) A read-only
success from each confirms the new tasks, queues and ACLs work.

## Roll back

Uninstall the new brokers with their `-Uninstall` switch, run the old installers
from the `750677f` archive, and `Rename-VM` back. Check out `750677f` (or
earlier) for the matching build code; the renamed build code will not find the
old client.

## Effects on existing media

Images already built or delivered (including the stable Ventoy ISO) are not
touched: they contain the old payload path and keep booting. Do not point
`X:\EVAC` qualification scripts at them. Fresh EVAC Scout media is built in step
6 and qualified as its own exact image.

## Note: task start permission

The previous elevation installer never set a security descriptor on its
scheduled task; it only worked because an earlier registration's permissions
survived re-registration. A fresh install therefore failed with "Access is
denied" when the unelevated client started the task. The renamed installer now
grants the technician read + execute on the task (the same descriptor the VM
broker installer uses: SYSTEM and Administrators full control, technician
read/execute only). Re-running the installer is idempotent.

## Note: uninstall deletes the broker's LogDisks and ExportedLogs

Each broker's `-Uninstall` removes its entire ProgramData folder, including the
VM broker's `LogDisks` (VHDX files) and `ExportedLogs`. Back them up before
uninstalling if you want them. Any VM disk still attached from the old
`CodexQualificationVM\LogDisks` path then prevents the VM from starting;
detach the dangling entries with `Remove-VMHardDiskDrive` (by controller
location) before booting. This happened during the first migration: four old
test disks were lost and detached; the VM's main disks were unaffected.
