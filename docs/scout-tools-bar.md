# Optional WinPE-native Scout taskbar

Scout still boots directly into its console. The optional WinForms taskbar
docks edge-to-edge at the bottom of the primary WinPE display. It reserves
that 44-pixel strip using the primary display's session work area
(`SPI_SETWORKAREA` with notification, without updating the user profile).
This is a repo-owned Windows-style launcher, with no WinXShell, PExplorer,
Explorer code or binaries, and no shell/appbar service dependency.

Changing the work area alone does not resize an already-maximized console.
The original WinPE startup script launches Prime first. Prime draws its splash,
then the taskbar reserves and verifies its work area and fits the existing
maximized console without taking the keyboard. Prime waits for that fit before
drawing the first interactive menu. The shortcut footer uses the last visible row.

While running in WinPE, the taskbar checks visible, unowned, captioned,
normally maximized windows on the primary display every 600 ms. It fits their
outer sizing borders around the reserved work area without restoring them,
changing focus or changing z-order. This covers tools that retain an old
maximized rectangle despite the work-area notification. A maximize operation
can briefly overlap the bar until the next check. Console cell rounding is
remembered so an unchanged viewport is not repeatedly resized. Later user
resizes use Scout's existing TUI resize/redraw handling. Normal/restored and
minimized windows are not repositioned. Secondary monitors and live display
resolution changes need separate qualification; restart the opt-in session
after a resolution change.

The reservation is session-only. Orderly shutdown restores it only if no
other app has changed it. A startup failure requests sidecar shutdown and
waits before drawing the menu; if shutdown cannot be confirmed,
the launcher skips the menu and leaves the basic shell available. Forced termination
cannot guarantee cleanup.

- The **EVAC Start** menu opens Scout, Browse Files, Chromium, PowerShell,
  or Command Prompt. There is no Close taskbar menu action.
- Open, unowned, titled app windows appear as buttons. Selecting a button
  brings that window forward, restoring it if minimized.
- Browse Files is a read-only window in its own Windows PowerShell STA process.
  A browser failure does not stop the taskbar. Repeated selection activates the
  existing window; closing it permits a fresh window next time. The initial
  list contains drive letters without probing each drive. Open a drive to
  browse its folders, including `EvacVhdxCaptures` when present. It can copy a
  selected path and preview text logs. Its initial bounds stay above the bar,
  including at 640x480. Startup and navigation errors record the stage and
  exception code, without file paths or contents, in
  `%TEMP%\EVAC-Scout-BrowseFiles.log`.
- Chromium uses the existing portable package and remains WinPE-only.

Use Start-Prime.ps1 -ToolsBar to opt in, or set `Platform.ScoutToolsBar` in a
WinPE image's launcher configuration. Without either, startup is unchanged.
Outside WinPE only the switch starts the optional bar; it does not reserve the
work area, resize other windows or use the readiness handoff. `-NoTui` disables
both the splash and taskbar.

True exclusive fullscreen applications can bypass desktop window management;
they need their own windowed-mode support. Borderless fullscreen is also
outside the captioned/maximized compatibility path. Arbitrary third-party
fullscreen applications are not guaranteed to honor the reservation or leave
the bar visible. The Windows APIs distinguish maximization from application
fullscreen behavior; see [Window Features](https://learn.microsoft.com/en-us/windows/win32/winmsg/window-features)
and [SystemParametersInfoW](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-systemparametersinfow).

Use Start-ScoutToolsBar.ps1 -SmokeTest in Windows PowerShell 5.1 STA to
check C# compilation, control setup, 1024x768 reservation geometry, maximized
sizing borders, low-resolution browser bounds and open-app button lifecycle.
The Start menu action launches an off-screen browser in its own process,
checks its native visibility, handle, real drive rows, navigation and read-only
text preview, tests an isolated startup failure, then tests reuse, close and
reopen. It does not reserve the host desktop or resize host windows.
`tests/unit/Prime.ScoutTaskbar.Tests.ps1` uses disposable stub processes and
named events to check startup ordering, failure fallback and opt-in/WinPE gates.

Still required in an exact-media WinPE boot at 1024x768: verify work-area
bottom 724 once the taskbar appears; Prime owns the keyboard on the first menu,
and the footer is fully visible above the bar; minimize/restore/remaximize
Scout; maximize PowerShell, Command Prompt and Browse Files; exercise file
navigation and log preview, switching and browser reopen; verify orderly
cleanup restores the work area. These host checks do not establish boot
qualification.

## Explorer++ file manager

Every confirmed Scout build automatically bundles the latest stable x64
Explorer++ from its official GitHub release. This applies to the graphical
Builder and scripts, with no checkbox or switch. Reviews and dry runs do not
download it. A missing or unverifiable download stops the build.
It is not Windows Explorer and uses no
Macrium code or files. EVAC does not host or vendor the executable or sources.
The builder verifies the upstream archive digest and records the exact tag,
archive hash, source URL, and payload hashes inside the image.
Before servicing WinPE, Builder snapshots all verified Explorer++ files in
the build workspace and verifies them again when copying them into the image.

Open **Browse Files** from either the taskbar or **Maintenance & Tools**.
Explorer++ can change files on any writable disk; use care on recovery targets.
Older images without Explorer++ retain the read-only taskbar fallback.

Explorer++ is a separate GPL-3.0 program. The package includes its upstream
license and readme. The package manifest identifies the exact corresponding source.

Before distributing an ISO containing it, also arrange corresponding
source access and notices consistent with the upstream license.
