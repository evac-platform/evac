# Restore completion power actions, VM boundary check -- 2026-12-02

## Scope

Scout 1.2.2.2 adds an opt-in completion choice to the restore confirmation:
`Y` stays in recovery (default), `R` reboots and `S` shuts down, only after a
verified restore and cleanup. This record covers the native WinPE power
boundary in the disposable `EVAC-Scout-Qualification` VM, driven through the VM
broker. It does not cover a full restore, and it does not verify that restored
Windows boots.

ISO: `EVAC-Scout-1.2.2.2.iso`, SHA-256
`55c967ee36a8c118502676e64003b46f1ead693b7cfbbe95ced570041ac7e3b4`.

## Automated evidence

- Full Pester suite: 1,424 tests, 1,423 passed, zero failed, one skipped.
- Windows PowerShell 5.1 focused restore and launcher files: 103 passed.
- Cleanup-failure cases confirm a cleanup error prevents the queued power action.
- `tools/Test-Repository.py` and `tools/Test-PowerShellSyntax.ps1` passed.

## VM evidence

- Boot used `Set-VMDvdDrive`, `Set-VMFirmware` and `Start-VMFromDvd`.
  `wpeutil UpdateBootInfo` then `PEBootType` reported `Ramdisk:OpticalDrive`.
- The guest `launcher\config.psd1` reported `Version = '1.2.2.2'`. Bootstrap
  reported `IsWinPE=True`, `WpeUtilPath=X:\windows\System32\wpeutil.exe`, and
  `Stop-PrimePlatform -Action` accepted `Shutdown` and `Reboot`.
- Reboot: `Stop-PrimePlatform -Action Reboot` from the guest. VM uptime reset
  from 00:05:21 to under 15 seconds and the firmware restarted. It stopped at the
  UEFI boot summary because no Space key answered the DVD prompt; this is the
  documented harness behaviour, not a product result.
- Shutdown: `Stop-PrimePlatform -Action Shutdown` after a 40-second pause. A
  console screenshot showed the call pending, and the VM went Off about 40 seconds
  later with no broker `Stop-VM` issued. An earlier shutdown run was discarded as
  ambiguous because stray keystrokes had reached the TUI.

## Limits

The VM check exercises the launcher's `wpeutil reboot` and `wpeutil shutdown`
handoff only. Ordering (verification, custody release, cleanup, then power
action) and the no-action paths for failure and cancellation are covered by unit
tests. A real restore followed by reboot into the restored Windows remains an
outstanding gate.
