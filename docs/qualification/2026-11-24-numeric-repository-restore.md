# Numeric repository identity restore fix -- 2026-11-24

Release `WinPE-Recovery-20261124-r2`, built from clean `81e7965`, supersedes r1.

The physical r1 test passed source inspection, erased/rebuilt the selected
target disk, then failed restore planning with `RepositoryDiskStableId must be
a stable identity, not a disk number or drive letter`. Earlier physical
analytics identify the repository USB by numeric serial `03046424112125063741`.
The shared deployment/restore identity validator rejected every numeric string,
while capture already accepted numeric disk stable IDs bound to fresh inventory.

Restore/deployment now use the same guarded behavior: a numeric disk stable ID
must match exactly one fresh inventory disk. No disk-number lookup is performed.
Numeric partition IDs, drive letters, unknown numbers and duplicate stable IDs
remain rejected. Restore execution independently revalidates the source and
target as before. The failed physical attempt did not apply the WIM; the image
remains in the repository and the target is prepared for option 1.

Validation:

- Windows PowerShell 5.1: all 31 volume-restore tests passed, including planning
  and mocked execution from the reported numeric-serial repository, numeric
  target identity, and rejection of disk numbers/numeric partitions/duplicates.
- PowerShell 7: all 64 volume-restore, deployment planning/execution/integration
  and overwrite-TUI tests passed. Source-only repository and diff checks passed.
- All 18 artifact checks passed. Existing local ADK and prepared Chromium/WLAN
  bundles were used; source WIM unchanged, marked workspace removed.
- The exact r2 ISO booted the disposable Generation 2 qualification VM to the
  TUI. No guest disk mutation or restore was performed; VM stopped afterward.

| Artifact | SHA-256 |
| --- | --- |
| WIM | `765981157286224ded9c93a7dc460fb2ce302e5c25dd574dbcb89520229c67ed` |
| ISO | `c8ab3cb6ce7923c659837aacd202a9ac076fbde72c3b40d4558141da3bb0f082` |

Delivered to `Z:\WinPE-Recovery-20261124-r2.iso` on the verified
`\\TRUENAS\home-server` mapping, with copied checksum matching `dist/`.
The r1 share ISO was archived and remains the immediately preceding local
fallback. Older local r7 artifacts were removed; captured images, analytics,
other tools and archived share ISOs were preserved. No USB delivery was requested.

Physical retry using Restore option 1, application verification, boot-file
verification and restored Windows boot remain outstanding. Unit tests and a
successful WinPE boot do not establish physical restore completion.
