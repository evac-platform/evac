# Boot qualification

## Current evidence -- surveyed 2026-10-28

The latest recorded candidate, `OverwriteRestore-20261020-r3`, booted in the
fixed disposable Generation 2 UEFI VM and passed native tests of partition
replacement and whole-disk restore. Its source was a synthetic WinPE fixture;
image application, BCDBoot, structural verification and recovered canary do not
prove that a restored real Windows installation boots. `BootTested` remains
false for the restored fixture. See the
[overwrite record](../../docs/qualification/2026-10-20-restore-overwrite-vm.md).

Physical Framework/Ventoy capture of Windows-Test2 is separately audited in the
[physical capture record](../../docs/qualification/2026-10-11-physical-capture.md).
Next, restore genuine Windows to explicitly selected marked disposable storage,
boot it and verify installation identity/content. Physical testing of the new
overwrite modes and broader hardware qualification remain required. Retain exact
build/image hashes, target identities, native logs, journals and boot evidence.
Test only the latest candidate; keep one previous build as an untested fallback
under the [retention policy](../../docs/roadmap.md#retention-and-delivery).

## Embedded runtime self-test

These tests run only inside an actually booted candidate WinPE image. They are
not ordinary CI or mocked Windows/ADK integration tests.

From the WinPE command prompt, run the embedded read-only self-test and write
the evidence to explicitly selected removable or network storage:

```powershell
$evidencePath = Read-Host 'Explicit path for runtime qualification evidence'
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File `
    "%SystemDrive%\RecoveryPlatform\src\Qualification\Test-RecoveryPlatform.ps1" `
    -EvidencePath $evidencePath
```

Select the evidence destination explicitly. The script never discovers or
selects a disk, volume, or drive letter. It verifies the WinPE environment,
Windows PowerShell version, Storage and DISM modules/cmdlets, WMI and CIM
queries, the embedded build identity, and imports the core Recovery Platform modules. A passing result is
boot/runtime evidence for that exact candidate; it does not qualify other WIMs.
