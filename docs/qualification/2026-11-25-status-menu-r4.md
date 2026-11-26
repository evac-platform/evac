# Clean main menu preview -- 2026-11-25

`WinPE-Recovery-MRIMG-preview-20261125-r4` was built from clean
`b3a95cd75f2d61dfc25bb7106124d9855d913c92`. The supplied TUI change hides the
platform status body at first boot and after Esc. Status remains available
through System Information > Home / Platform Status. Restore engines are unchanged.

- All 159 Windows PowerShell 5.1 TUI tests passed, zero failed or skipped.
- All 18 artifact checks passed, including source ADK WIM and profile checks.
- The exact ISO booted through `Start-VMFromDvd`. The guest reported
  `PEBootType = Ramdisk:OpticalDrive`.
- Console screenshots confirmed a clean main menu at startup, working explicit
  Platform Status navigation, and a clean main menu after Esc. The VM was stopped.
- ISO copies on the verified home-server share and Ventoy matched the source
  SHA-256. Preview r3 remains the fallback; older preview r2 was removed locally
  and from Ventoy. The preceding server ISO was archived.
- Ventoy's stable 1.0 ISO and complete menu configuration were hash-checked
  before and after delivery and remained unchanged. Stable local media is retained.

| Artifact | SHA-256 |
| --- | --- |
| WIM | `be111b7b44905e9f69380910ee9003e7380ada0ca52320b1523d38230a52d9d7` |
| ISO | `b73afb43c88697073f1b4e8f302a417f4c3f43ba8a3810bf7f9ee3419cefc137` |

Delivered as `WinPE-Recovery-MRIMG-preview-20261125-r4.iso` to
`\\TRUENAS\home-server` and `E:\WinPE`. Evidence is retained in ignored
`work/status-menu-*` records and `work/recovery-status-menu-r4-*.png` screenshots.
The public 1.0 release is unchanged; MRIMG physical boot qualification remains
separate from these menu checks.
