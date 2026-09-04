# Boot qualification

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
