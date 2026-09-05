# 2026-09-05 disposable-laptop discovery qualification findings

## Scope and artifact

This was a physical boot and discovery-only attempt. No capture, apply, format,
partition, boot repair, BCD change, or internal-disk mutation was authorized or
performed.

The candidate at commit `80af7542362674ba19eca00a41fc6b598263a00b` used build
profile `winpe-recovery-amd64-26100`, ADK `10.1.26100.2454`, and patched DISM
`10.0.26100.8972`. The corrected USB copy had SHA-256
`72D54421D6EE9DD522E149118A47A680621C47801239A28F09C2F58869E07818`.
It booted successfully through the operator-supplied Ventoy helper with SHA-256
`05E3AADD3374737546A8545C29405933CFF5325B0E26CC605DA942BF41A93137`.

This artifact is superseded by the required rebuild containing the fixes below.
Its boot result does not qualify the next artifact.

## Findings and bounded fixes

1. `PSHostRawUserInterface.ReadKey()` returned
   `System.Management.Automation.Host.KeyInfo`, while the TUI input function
   required `System.ConsoleKeyInfo`. The TUI now normalizes both shapes through
   their documented properties and virtual-key codes. It does not cast between
   unrelated structs.
2. `Import-RecoveryPlatformModule` emitted a Boolean for every successful import.
   `Start-RecoveryPlatform` therefore returned an array of Booleans plus the real
   context. PowerShell collection-member enumeration concealed this from simple
   status text, while the command layer correctly rejected the array. Bootstrap
   now emits exactly one `PlatformContext`, and the launcher enforces that count.
3. Runtime qualification force-imported modules inside short-lived child scopes.
   That could remove an initialized caller module, discard its replacement when
   the scope ended, and made the later TUI foundation check unable to resolve its
   exported functions. Qualification now performs non-forcing probes and imports
   and exercises the TUI within the same check scope. Default qualification still
   throws on any failed required check; `-NoThrow` only lets the discovery
   collector retain all check evidence.
4. `startnet.cmd` launched PowerShell with `-File` and allowed the process to end
   after a TUI failure. The technician landed back in CMD without the initialized
   command module or context. Generated startup now uses the absolute WinPE
   PowerShell path, establishes deterministic `PATH`/`PATHEXT`, and uses
   `-NoExit -File`. The launcher retains explicit global session variables for
   the interactive command host. A separately opened process uses the same
   launcher with `-NoTui` as its supported read-only rehydration entrypoint.
5. Console maximization is attempted through the native console window handle.
   Every failure is caught and reported only as verbose output, so it cannot
   block bootstrap, TUI, or fallback.
6. A repo-owned discovery collector now runs runtime qualification, preflight,
   cached storage inventory, and offline-Windows discovery as independent
   read-only phases. Optional persistence requires a technician-supplied path
   mapped to a discovered external disk with a stable disk identity.

Discovery did not reach disk inventory during this pass, so no laptop disk or
partition identity is qualified yet. The next physical test remains discovery
only.

## Console implementation survey

- [Microsoft PowerShell SDK documentation](https://learn.microsoft.com/dotnet/api/system.management.automation.host.pshostrawuserinterface.readkey)
  establishes that RawUI `ReadKey`
  returns `System.Management.Automation.Host.KeyInfo`, whose supported fields are
  `VirtualKeyCode`, `Character`, `ControlKeyState`, and `KeyDown`. This is the
  authoritative contract adopted by the fix.
- [PSMenu](https://github.com/Sebazzz/PSMenu) is a small PowerShell console-menu project with an available license and
  familiar navigation, but adopting it would duplicate the existing navigation,
  rendering, and command-boundary code and add a runtime module dependency. It
  was not imported.
- [PSSnips' published TUI pattern](https://www.powershellgallery.com/packages/PSSnips/3.2.0/Content/Public%5CTUI.ps1)
  reads RawUI virtual-key codes 38/40/13 and the
  `Character` field. That independently supports the chosen normalization
  pattern, but no code was copied and its package/license provenance was not
  strong enough to add as a dependency.
- [Terminal.Gui Designer](https://github.com/ironmansoftware/terminal-gui-designer)
  is MIT-licensed but requires bundled `Terminal.Gui.dll`
  and `NStack.dll`. [PowerShell ConsoleGuiTools](https://github.com/PowerShell/ConsoleGuiTools)
  is also MIT-licensed, requires
  PowerShell 7.2+, and is archived. Both conflict with the Windows PowerShell 5.1
  WinPE and dependency-light launcher boundary and were rejected.

No third-party code or binary was added. The small native PowerShell host adapter
reduces risk and preserves the existing TUI architecture.
