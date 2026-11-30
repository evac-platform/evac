# Operator status update - 2026-11-29

Recorded from the operator's report and supplied screen photo on November 29.
These are report dates; exact test dates, build/image hashes and logs were not
supplied. Do not assign these results to a specific ISO.

- Maximum-compression capture and restore completed successfully, as reported
  by the operator. Restored-Windows boot/sign-in and the target preparation
  mode were not separately stated for this test.
- Wi-Fi still does not work. Adapter, driver and failure details were not
  supplied; service start and hardware association remain unqualified.
- VHDX testing is in progress. The operator confirmed **Used space** mode
  (skip NTFS free clusters), rather than the Whole disk mode. The supplied
  EVAC Prime screen reports
  Whole-Disk VHDX Capture failed: `VHDX read-back failed: Logical disk mismatch
  at byte 3429314590.` The displayed exception wraps `CheckResult`.
  A `.partial` staging path is reported under `F:\EvacVhdxCaptures`.
  Preserve failed staging for investigation. No successful VHDX capture or
  captured-Windows VM boot is established by this attempt.

## Earlier results retained

The November 25 report established uncompressed whole-disk restore followed
by Windows boot and sign-in, and successful physical browser testing. It does
not establish Maximum-compression Windows boot or all browser scenarios.
See [roadmap](../roadmap.md) and
[latest Scout media record](2026-11-26-evac-scout-vm-boot.md).

## Attached-drive inspection - 2026-11-29

The operator attached the destination SanDisk USB drive. The plan's destination
serial, disk size and NTFS partition offset/size match the attached device.
The original `F:` destination is `G:` on the inspection host. Files were opened
read-only; the VHDX was not attached or mounted, repaired, modified or published.

- `failure.json` confirms Used space capture operation
  `907940f3-4edf-4e5c-ae0a-b880adb0db1c` was incomplete, with zero verified disks,
  publication blocked and no source-flag restoration errors recorded.
- `disk-001.vhdx` is 59,755,200,512 bytes and represents a 500,107,862,016-byte
  NVMe source disk (512-byte logical sectors, 4096-byte physical sectors).
- The reported mismatch at disk byte 3,429,314,590 lies in the NTFS `$LogFile`
  metadata stream, 30 bytes into its first `RSTR` restart page. This page's
  update-sequence array begins at offset 30, so the first reported difference
  is in the restart page's update-sequence value.
- Independently decoding the captured NTFS `$Bitmap` and reconstructing the
  483 preservation ranges reproduces the plan's exact sparse-map SHA-256:
  `c63eae84c4823e371b92140aae8ffb95ee2dd6521ec071521d991f70a7a9492b`.
- All 28,491 expected payload blocks are mapped. No missing, unexpected,
  duplicate or out-of-file payload mapping was found; payloads are contiguous.
  This checks allocation and mapping, not equality with the absent source.

The evidence points toward NTFS journal metadata changing during the attempt,
rather than a simple used-cluster omission. This is an inference, not a proven
cause: the laptop source disk is not attached, and the failure record does not
retain the actual protection flags or any Windows flag-change refusal. Current
code permits capture after a critical-disk refusal to make the source read-only
or offline, so source consistency needs investigation. An empty restoration-
error list does not prove the source was successfully protected during capture.
Do not bypass verification or promote this image as a verified backup.

## Earlier read-only refusal - operator context

The operator recalls that the laptop source refused to become read-only; Windows
was shut down before using the recovery environment. Git history corroborates
an earlier workaround: commit `89c4941` (2026-11-06), "Continue VHDX capture when
Windows refuses flags on a critical disk", made storage error 41009/critical-
disk refusals nonfatal and relied on full read-back verification. That behavior
is still present in `Protect-PrimeVhdxSource`.

Requiring the same rejected disk flag without another way to establish source
consistency would restore the original blocker, rather than make this laptop
capture succeed. Investigate why WinPE refuses the attribute changes and how to
hold the selected source stable on that same laptop. Preserve byte-for-byte
verification; do not ignore journal differences. The failed attempt's actual
protection state and exact refusal are still not retained in its failure record.

## Portable diagnostic kit

Added `tools/VhdxDiagnostics` for a laptop-side run with existing Scout media.
Discovery lists disks for explicit selection, binds a separate report destination
and saves a baseline first. Optional reviewed tests independently attempt and
restore disk flags, or acquire all discovered source volume locks together and
release them. Error chains, actual flags and cleanup failures are retained.
No capture-engine behavior is changed. Read-only/offline and lock probes remain
to be run on the laptop; no real storage-state tests were run on this host.

Validation: 17 focused tests passed under Windows PowerShell 5.1 with storage
changes mocked. Native helper compiled under 5.1. Read-only host discovery found
all three attached USB partitions/volumes and the matching failed capture record.
See the [kit instructions](../../tools/VhdxDiagnostics/README.md).

Delivered the diagnostic kit to the identity-verified SanDisk tools partition at
`G:\scripts\EVAC-VhdxDiagnostics`, with root launcher
`G:\EVAC-Vhdx-Diagnostics.cmd` (drive letter can change in WinPE). All seven kit
files were compared against the local package, including source/license
SHA-256 entries. Existing captures and ISO files were not changed. Use option
4, Both checks, on the laptop and retain its JSON report for investigation.

## Laptop diagnostic results - 2026-11-29

Inspected the returned report `diagnostic-20261129-125853-33fadd23.json` from
12:58-12:59 EST. It binds to the same Samsung 970 EVO Plus 500 GB NVMe source
and partition layout as the failed capture. WinPE is 5.1.26100.1, booted from
`Ramdisk:OpticalDrive`, with Windows directory `X:\windows`.

- Source `IsBoot=false`, `IsSystem=false`; no page files were found.
- `Set-Disk -IsReadOnly true` failed with `StorageWMI 41009,Set-Disk` and
  "Operation not supported on a critical disk." This confirms the actual
  refusal despite the disk not being reported boot/system.
- An independent `Set-Disk -IsOffline true` succeeded. The diagnostic restored
  the original online/read-write state, with no restoration errors.
- Both the EFI FAT32 volume and Windows NTFS volume were locked together
  successfully. Both locks released without errors.
- The combined probe and final discovery completed without a probe error.

The current capture fallback stops attempting protection after a read-only
refusal and therefore skips the independent offline operation demonstrated
here to work. The evidence supports investigating independent flag handling
and held volume locks for a stable allocation-map/capture/read-back sequence.
The report does not explain Windows's internal critical-disk classification,
qualify a full capture with locks held, or establish that read-only succeeds
when attempted after taking the disk offline. Full byte verification remains
mandatory. No laptop disk was mutated during inspection of this returned USB.

## Offline-option laptop result: locked metadata query failure

The operator's next photo and returned SanDisk records identify operation
`3e552807-5ef0-41a9-8f5c-adbaf6ab21e7` in `UsedSpaceOffline` mode. Preparation
failed in `SourceVolumeLock.ReadMap` at filesystem control `0x00090064`
(`FSCTL_GET_NTFS_VOLUME_DATA`) after the locks were acquired. The disk had not
been taken offline yet. Zero disks verified, publication was blocked and no
source-flag restoration errors were recorded. The failed folder contains only
small records; its records were retained for investigation.

The attempted post-lock filesystem query was an implementation error. NTFS
regards a locked volume as dismounted. The 1.1.1 correction reads boot/MFT/$Bitmap
metadata directly through the source disk while holding the volume locks,
compares its map to the independent online reviewed fingerprint, then requires
offline state before capture. Raw physical reads are sector-aligned, including
the last partial bitmap page. NTFS 3.0/3.1 and 512-byte logical sectors are the
supported initial scope; unsupported metadata fails before capture.

## November 30: structural inspection and missing run evidence

The operator reports that capture `37bff44a-fa64-40dc-bf74-26c95ecea01a` reached
verification on 1.1.1. Its `.partial` folder on tools contains only the VHDX,
`plan.json` and `source-protection.json`. No saved read-back, file hash, final
source-restoration or publication result was found. The 1.1.1 code has no
separate persistent VHDX run log; general WinPE session logs are not
automatically retained on tools. The interruption stage cannot be established
from those three files.

The operator relayed another computer's inspection: VHDX checksums/geometry,
GPT copies/bounds, EFI/BCD and the NTFS metadata checks performed passed; there
is no parent dependency. The original was preserved without mounts, repairs or
boot attempts. This is reported structural evidence, not a locally reproduced
inspection, successful source-byte comparison or a Windows boot result.
A hash-verified working-copy Generation 2/UEFI boot test was proposed.

Scout 1.1.1.1 adds a destination-local event journal, saves validated read-back
before file hashing and records source restoration separately. It cannot
reconstruct missing evidence for this existing capture.

## November 30: operator confirms Hyper-V boot

The operator subsequently confirmed that the captured VHDX worked and booted in
Hyper-V. This establishes an operator-reported successful boot of the 1.1.1
laptop capture. VM generation, sign-in/application checks and a boot-test report
were not supplied; no local reproduction is claimed.

The operator suspects that the laptop lost power during verification. That is
a plausible explanation for the missing completion records, not a confirmed
cause. Full source-byte comparison, final source-state restoration and capture
publication remain unconfirmed. Successful boot does not supply those results.

The operator plans to delete the original VHDX and repeat capture. No deletion
was performed by this agent. The next retest should use 1.1.1.1, retain the new
destination-local records and establish completion of verification, hashing,
source restoration and publication separately from VM boot.
