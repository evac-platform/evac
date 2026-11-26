# Experimental MRIMG integration -- 2026-11-25

Candidate `WinPE-Recovery-MRIMG-preview-20261125-r1` was built from clean
`b4bd1c6f554e92bf28cebd1c097985fe28072028` on the local
`feature/macrium-restore-preview` branch. The public 1.0 release/tag is unchanged.

## Scope and review

The supplied handoff adds an independent C# reader/decoder and guarded
PowerShell whole-disk restore for the inspected Reflect 8 format variant.
Integration changes are confined to MRIMG code, its command/menu wiring,
tests, documentation and exclusion of `.mrimg` inputs from tracked artifacts.
No DISM/WIM engine, existing capture/restore implementation, deployment engine,
launcher configuration or build profile was changed relative to `4dcca1d`.

Hardening includes a continuous write-denying source lease, stable source
disk/partition binding, repeated target eligibility checks, WinPE-only physical
opening, opened-device-number/geometry checks, read-back and post-rescan layout
verification, bounded cancellation, operation journals and explicit partial
failure handling. Parser checks include version/naming limits, DTD prohibition,
GPT CRCs/ranges/unique GUIDs/complete partition coverage/non-overlap, resource
limits and foreign-file references even on empty block records. Partition data
is flushed before the backup and primary tables are published.

This trial permits complete GPT, 512-byte-sector, format-7 Reflect 8 full images
using the inspected first-full-file convention. Encryption, backup chains,
partial disk images, MBR/4Kn restore and network-source restore are not enabled.
The [format and test guide](../macrium-reflect-image.md) records further limits.

## Automated and exact-ISO evidence

- All 1,063 Windows PowerShell 5.1 unit tests passed, zero skipped, including
  the existing DISM/WIM regression tests.
- All 44 focused MRIMG/parser/menu tests passed under both Windows PowerShell
  5.1 and PowerShell 7. Storage mutations were mocked or used memory streams.
- Source policy/link checks, PowerShell parsing, diff checks and source secret
  scanning passed. The supplied source ZIP's SHA-256 is recorded in the guide.
- All 18 artifact checks passed. Source ADK WIM unchanged; marked completed
  build workspace removed.
- The exact ISO booted the fixed Generation 2 VM to the TUI. Deployment showed
  the experimental MRIMG entry separately from Windows-volume WIM restore.
- Inside that WinPE boot, the in-image reader compiled and verified both blocks
  of a generated 37,221-byte MRIMG fixture: IsSupported=True,
  FullVerification=Passed, VerifiedBlocks=2. The fixture was written to RAM disk
  only; no physical restore target was selected or opened.
- UpdateBootInfo reported `Ramdisk:OpticalDrive`. The VM was stopped afterward.

## Independent read-only check of the operator's real image

The completed home-server copy was opened read-only with the final committed
reader. No target planning, native physical-disk opening or restore was invoked.

| Property | Result |
| --- | --- |
| Reflect version | 8.0.7783 |
| File bytes | 29,886,184,617 |
| Layout | GPT, 512-byte sectors, four captured partitions |
| Original/required target bytes | 500,107,862,016 |
| Captured data bytes | 59,365,007,360 |
| Stored blocks checked | 432,280 of 432,280 |
| Verification | Passed; every indexed stored block matched its recorded MD5 |
| Metadata MD5 | `d007cbf8e1a44dcdf7a63bf7f085bbf9` |
| Elapsed | 692 seconds over the network |

An initial read-only pass was stopped and restarted against the final reader
with the sequential-read seek optimization; the table above records the
completed final run. The source file was never opened for writing. The handoff's
scratch-file restore and filesystem-check claims remain separately attributed;
they were not independently reproduced by this block-verification run.

## Artifacts and delivery

| Artifact | SHA-256 |
| --- | --- |
| WIM | `dabf3fa069d694bf799bf05cd26cd78ce84273ec48ec80cfcd6fe06bf46ba76d` |
| ISO | `8c2cc84e765da0c7e863fbf2d1fb10a3b8075025ee76bba77805e909ae3a5262` |

The ISO was copied to the verified `\\TRUENAS\home-server` mapping as
`WinPE-Recovery-MRIMG-preview-20261125-r1.iso`; its copied checksum matched.
Stable r3 remains the local fallback; superseded share ISOs are archived.
USB delivery was not requested for this preview.

## Pending operator qualification

Real WinPE physical-disk clearing, device writes, rescan and Windows boot/sign-in
are not qualified. The operator will test a disposable local spare disk using
the original image. Select the leading choice number from the list, then verify
the actual disk number/model/capacity/serial in the review. The target must meet
the exact minimum size above and use 512-byte logical sectors. Keep the source
image on a separately inventoried local disk; a NAS copy is sufficient for
read-only verification but not this first native restore trial.

Do not promote this feature to a supported release or infer native Windows boot
from checksum, file/memory-stream, or synthetic WinPE reader tests.
