# Restore overflow and console details release -- 2026-11-24

Release: `WinPE-Recovery-20261124-r1`, built from clean source `64bbe93`.
The physical November 24 r7 analytics reported capture success and restore
inspection failure before erase: `Math.Max` selected Int32 for a
6,887,114,770-byte margin. This release uses UInt64 operands and preserves the
existing one-GiB/ten-percent margin policy. It also includes wrapped result
text, the D full-details pager and numbered catalog image selection.

## Source and artifact validation

- The exact reported arithmetic overflow was reproduced in Windows PowerShell
  5.1 before the fix. The regression now returns 75,758,262,470 required bytes
  for a 68,871,147,700-byte expanded fixture. Small-image minimum reserve and
  UInt64 overflow rejection pass too.
- Windows PowerShell 5.1: 36 focused capacity, volume-restore and details tests
  passed. PowerShell 7: the same tests plus overwrite-TUI coverage passed
  (46 tests). Separate broad TUI/details coverage passed 67 tests.
- PowerShell syntax, source-only repository policy and diff checks passed.
- Existing local ADK 26100 and prepared Chromium/WLAN bundles were used.
  All 14 optional components were serviced; source WIM remained unchanged and
  the marked build workspace was removed. All 18 artifact checks passed.

| Artifact | SHA-256 |
| --- | --- |
| WIM | `202fff4103bde5c175d418d3a74630883e00d8056cecccda6f033c447534f2ed` |
| ISO | `777c1e029a1acae3109ddd7fde028b132846cfd3e5c837523f5926326776f1d6` |

## Native boot and delivery

The exact release ISO booted the existing disposable Generation 2
`WinPE-Qualification` VM to the recovery menu. The menu showed wrapped result
rows and D/full-details overflow hints. Screenshots and validation JSON are
retained in ignored `work/` files prefixed `recovery-20261124-r1` and
`recovery-validation-20261124-r1`.

The VM broker reported accepted keyboard injections, but no navigation or
details-view changes appeared on screen. Native paging and the guest arithmetic
probe were therefore not established; unit coverage is not presented as native
workflow qualification. No capture, restore or disk mutation was attempted in
this boot test. The VM was stopped afterward.

The ISO was copied to `Z:\WinPE-Recovery-20261124-r1.iso` after confirming that
Z: maps to `\\TRUENAS\home-server`; the copied SHA-256 matches `dist/`.
The preceding r7 share ISO was archived in `WinPE Recovery - Old Builds`.
Local `dist/` retains the new release and immediately preceding r7; obsolete r6
artifacts and sidecars were removed. USB delivery/retention remains pending
because no removable USB is connected. Captures and analytics were preserved.

Physical retry of the user's existing DISM capture, restore completion and
restored Windows boot remain outstanding. The arithmetic correction does not
by itself establish image integrity or a successful restore.
