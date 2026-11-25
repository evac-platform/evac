# Restore usability and EFI preparation release -- 2026-11-25

Release `WinPE-Recovery-20261125-r1` was built from clean source
`1a5f00f27b5dadc28d8b0c7849e03b80355a3eed`.

Restore now discovers suitable EFI partitions and assigns an access letter.
If EFI is absent, the review includes creation of a 260 MiB FAT32 EFI partition
using free space or a supported shrink of the explicitly selected empty Windows
partition. Capacity, original geometry and disk identities are revalidated.
Existing EFI partitions and other partitions are not reformatted. Option 2
performs preparation after its approved Windows format; option 3 retains its
complete GPT layout. Unsupported layouts or insufficient space stop safely.

Restore progress uses a single updating bar. Hashing shows measured progress;
native WIM application shows activity and elapsed time. Detailed errors and
DISM logs remain available.

One full image hash and native WIM inspection are reused within a protected
restore attempt while read-only file custody and fresh identity/metadata checks
hold. Lost custody requires full validation. Pre-erase source checks, target
checks, DISM integrity and final verification remain. New captures record
`VerifiedAtUtc` for display; saved dates do not authorize skipping validation.

Validation:

- All 130 related PowerShell 7 tests passed: EFI preparation, restore
  preparation/TUI/overwrite and command routing. The final 12 EFI tests also
  passed under Windows PowerShell 5.1. Storage mutations were mocked.
- Source-only repository policy and diff checks passed. Native DISM WIM
  inspection succeeded while the protected source read handle was held.
- All 18 artifact checks passed. The local ADK source WIM was unchanged and
  the completed build's marked workspace was removed.
- The exact ISO booted the disposable Generation 2 qualification VM to the
  recovery TUI with Home / Platform Status reporting Succeeded. The VM was
  stopped afterward; no guest disk mutation was performed.

| Artifact | SHA-256 |
| --- | --- |
| WIM | `e5f88788ad5f410ed7e1781d61129f4e8071f4ef8d58674d92ee903127e6658b` |
| ISO | `f5485e9eeb7790728d75f8c2dc3ef6ff301fad71c3091d60cffee68de4f57e5b` |

Delivered to `\\TRUENAS\home-server\WinPE-Recovery-20261125-r1.iso`
through the verified Z: mapping. The copied SHA-256 matches the local ISO.
The previous r2 ISO was archived under `WinPE Recovery - Old Builds` and
retained locally as the single fallback. Older local r1 artifacts were removed.
No USB copy was requested.

Native missing-EFI creation/shrink, compact restore progress and a complete
restore using this exact ISO remain pending physical or disposable-disk
qualification. The user reported that the previous restore over the old
installation appeared to work; restored Windows boot was not independently
verified. Unit tests and ISO boot do not establish those outcomes.
