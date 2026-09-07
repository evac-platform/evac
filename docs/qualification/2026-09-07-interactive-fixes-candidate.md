# Interactive-fixes qualification candidate — 2026-09-07

## Candidate identity

This candidate was built side by side with the earlier field-qualification
image; no existing WIM or sidecar was replaced.

- WIM: `dist/WinPE-Recovery-InteractiveFixes.wim`
- SHA-256: `8bc92b5ce73742587798d909105d83523de3d6d24caa686b828af83aab72039d`
- size: 501,955,244 bytes
- build plan: `d913766a-c1cd-4929-9970-39c8de39e4af`
- source commit: `a2571fceaca2e3c0670a1911e96930101e808759`
- source tree: clean; zero modified tracked paths and zero untracked paths
- source ADK WIM SHA-256: `fbcbdb1c6651ab3a69384e9d4f95f2c02321318603849453b252e21e827c8197`
- build profile: `winpe-recovery-amd64-26100` version `1.0.0`
- WinPE image version: `10.0.26100.1`
- provenance schema: `1.3`
- elevation broker: `1.3.2`

The `.sha256` sidecar contains the expected digest for detecting an incomplete,
altered, or incorrectly copied WIM. It is verification metadata and is not
loaded by WinPE during boot.

## Offline qualification

The artifact verifier passed every required check. An isolated mount of the
published WIM then confirmed:

- all 80 runtime payload files matched their recorded SHA-256 values;
- all 12 required neutral and `en-US` package identities were installed exactly
  once;
- `startnet.cmd` matched the generated startup content exactly;
- runtime provenance recorded the clean source commit above;
- each changed launcher, Bootstrap, Time, Diagnostics, Drivers, and TUI file was
  present with its expected hash;
- the verification mount was discarded and no mounted WIM remained.

The complete test suite passed under PowerShell 7.6.5 and Windows PowerShell
5.1: 376 passed, 0 failed, and 0 skipped in each host.

## Corrections represented by this candidate

This image bounds navigation to the visible console height, keeps Tools and
Command Prompt reachable, buffers multi-digit option numbers until Enter,
places Dump Analytics last, and replaces per-key full-screen clearing with
fixed-frame in-place rendering. Home retains time warnings and module errors.

Timezone application now prefers `Set-TimeZone` and falls back to `tzutil.exe`.
A missing `Win32_PnPSignedDriver` class degrades signed-driver inventory without
disabling the independent `drvload.exe` capability. Diagnostic PowerShell
starts through the supported `-NoTui` launcher; Command Prompt receives bounded
recovery context variables and starts in the platform root. Pressing `Q` returns
an explicit shutdown disposition and the launcher requests `wpeutil shutdown`
only after validating an active WinPE context and its recorded executable path.

## Exact physical qualification procedure

1. Copy this WIM and its `.sha256` sidecar to the Ventoy data partition without
   replacing or renaming an earlier candidate.
2. Hash the copied WIM and require the exact SHA-256 above before booting it.
3. Confirm Tools and Command Prompt remain reachable on the physical console.
4. Enter `11`, `12`, and `13`, followed by Enter each time, and confirm they open
   Diagnostic PowerShell, Command Prompt, and the final Dump Analytics option.
5. Move repeatedly with Up/Down and confirm ordinary movement no longer causes
   a full-screen flash or hides the bottom entries.
6. In Diagnostic PowerShell, confirm `$PlatformContext` and `$CommandCatalog`
   exist, then type `exit` and confirm control returns to the TUI.
7. In Command Prompt, run `set RECOVERY_`, confirm the three bounded context
   variables are present, then type `exit` and confirm control returns.
8. Confirm Home retains any timezone or module warning long enough to record it.
   Confirm the Drivers page distinguishes inventory availability from driver
   loading availability.
9. Use the final Dump Analytics option and return the complete JSON/text pairs.
10. After all evidence is safely written, press `Q` and confirm the machine
    shuts down rather than returning to a shell.

No capture, deployment, layout, boot repair, driver loading, BitLocker
remediation, formatting, or other destructive operation is authorized by this
qualification procedure.

> Historical candidate warning: this WIM predates the Time correctness safety
> redesign. Its automatic offline-timezone behavior must not be used as the
> expected behavior for a new qualification. See
> [Time correctness](../time-correctness.md).
