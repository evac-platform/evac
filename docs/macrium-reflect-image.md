# Macrium Reflect 8 image restore (.mrimg)

This path is independent of the DISM/WIM engine. On November 25, the operator
reported successful MRIMG restores both over an existing disk and to a wiped
disk. The experimental label is removed in 1.1.0. Support remains limited to
the image formats listed below. Windows boot/sign-in results for these MRIMG runs were not separately
reported.

Deployment > **Restore Macrium Reflect Image (.mrimg)** restores a full disk
image made by Macrium Reflect 8 to one explicitly selected whole disk, without
any Macrium software. It sits beside Restore Windows Volume and follows the same
rules. You choose the image and the disk by number, review once and answer Y.

That confirmation also accepts **R/r** to reboot after verified success or
**S/s** to shut down after verified success; **Y/y** keeps recovery open. Failure
or cancellation stays in recovery. See [completion choices](tui-interaction-model.md#restore-completion-choices).

## What it does

1. Searches connected drives (root and two folder levels) for `.mrimg` files
   and lists them by number. A typed path is offered only when none are found.
2. Reads the image's index and checks its own checksum. It shows the source
   computer, Reflect version, creation time and the imaged partitions.
3. Lists the disks that can receive the image, with a reason for every disk it
   leaves out:
   - disks holding the image file;
   - Ventoy boot media;
   - boot, system, offline, read-only, protected or unknown-state disks;
   - disks with another sector size;
   - disks too small for the imaged layout.
4. The review names the disk (model, size, bus, serial and ID). It lists every
   partition that will be destroyed, shows the new layout and the image checksum.
   One `Y` starts the restore.
5. Execution re-plans from fresh discovery and refuses if the image or the disk
   changed. It then:
   - holds the source image open read-only through verification and restore,
     and checks every indexed stored block against its recorded MD5
     before anything is erased;
   - clears the disk;
   - writes partition data, then the backup GPT, and the partition table **last**;
   - reads every written block back and compares it with the image checksums;
   - asks Windows to rescan the disk.

Partitions are restored at their original offsets and sizes. Disk and partition
GUIDs are kept, so Windows and its BCD entries find their volumes again. A
larger target keeps the extra space unallocated after the last partition, and
the GPT is adjusted to the new size. A smaller target is refused; shrinking is
not supported. If another connected disk carries the same disk GUID (usually
the original disk), the target is refused until that disk is disconnected.

If a failure happens after the disk was erased, the message says so. The image
file is never changed. Reinspect the target and review a fresh plan before any
retry. Failure results carry the operation journal and whether mutation began.

## Supported images

This trial permits one self-contained **full** disk image, one complete GPT
disk, 512-byte sectors, format version 7 written by Reflect 8, with the block
encoding described below (reported with default compression or none).
Custom capture names, disabled image-ID prefixes and renamed `.mrimg` files
are allowed. Neither the external name nor the recorded original name must
match the image ID. Split metadata, partition file references and every block's
file number are checked independently; files needing another backup are refused.
All active GPT entries must have exactly matching captured extents. Partial
disk images, missing partitions, overlapping extents and unsupported variants
are refused before erasure. FAT32, NTFS, MSR and recovery partitions restore
their captured data blocks at the original positions. The
data is copied block by block, so the file system type does not matter.

MBR and 4Kn restore are inspection-only in this preview. Restore requires a
source file on a separately inventoried local physical disk with a stable
partition identity. UNC and mapped-network image sources are not enabled for
restore yet; read-only inspection and verification can use them. Put the image
on separate local USB storage for the WinPE spare-disk trial. Skipped free
blocks are not written; this operation does not securely wipe old free-space data.

Refused with a reason, never guessed:

- encrypted or password-protected images;
- incremental, differential or split images (blocks stored in another file);
- multi-disk images;
- file-and-folder backups;
- MBR or 4Kn restore, hybrid GPT/MBR and unknown format revisions;
- images from Reflect versions other than 8.

## Qualification so far

The integrated preview independently checked the real home-server image:
all 432,280 stored blocks matched their checksums in 692 seconds. The exact
preview ISO also booted and compiled/verified a synthetic image inside WinPE.
See the [integration qualification](qualification/2026-11-25-mrimg-preview.md)
for exact artifacts, scope checks and the still-pending physical restore/boot.

The CraftAnything handoff **reports** measurements on 2026-11-25 with the
operator's image. Those measurements were not independently reproduced merely
by importing this handoff. It was 29.9 GB, made by
Reflect v8.0.7783 from a 500 GB Samsung 970 EVO Plus GPT disk with four
partitions: EFI FAT32, MSR, Windows NTFS and recovery NTFS.

- All 432,280 stored blocks decoded and matched their recorded MD5 (2 min 9 s).
- A whole-disk restore into a 500,107,862,016-byte scratch disk file wrote
  55.0 GB of partition data and read back all 59.4 GB of image data correctly
  (3 min 19 s including read-back).
- `sgdisk -v` found no GPT problems. The primary and backup tables were both
  valid.
- `fsck.fat -n` passed on the EFI partition, and `BCD` opens as a registry hive.
- `ntfsfix -n` processed the Windows volume successfully. It lists the full
  Windows tree; `SYSTEM` opens as a registry hive and `notepad.exe` starts with
  `MZ`.

The guarded PowerShell execution path, menu and commands are covered by mocked
Pester tests. The tests also build a synthetic `.mrimg` and restore it into
memory, so CI does not need a real image.

**Still to qualify:** a restore to a real disk in WinPE (`\\.\PhysicalDriveN`
writes, `Clear-Disk`, rescan), followed by a Windows boot. Handoff reports and
synthetic tests are separate from native WinPE qualification. Use a disposable
target disk first, preferably on the original hardware; no driver injection or
cross-hardware boot adaptation is provided.

## Integration safety review

Source handoff SHA-256:
`75e13633a02a43a59d1a45841e21bbf98c3e7c9fcd78a2c44d88bd74bbb7bec9`.

The integration adds continuous write-denying source custody, source disk and
partition binding, repeated eligibility/identity checks, native opened-device
number verification, an operation journal, bounded step cancellation, explicit
rescan errors and parser limits. XML DTDs are prohibited. GPT checks cover CRCs,
usable ranges, unique identities, complete captured coverage and non-overlap.
Target size and generated backup-GPT placement are checked before clearing.
Even zero-length index entries are checked for foreign-file dependencies.
MD5 checks are compatibility/integrity checks, not authentication of an image.
Macrium's [verification documentation](https://reflect.macrium.com/webhelp/1221.htm)
describes the block/index checksum model; it does not validate this reader.

The reader's provenance is recorded in [format provenance](FORMAT-PROVENANCE.md).
No Macrium executable, library, SDK, driver or original image is added to this
repository.

## Local WinPE test sequence

1. Keep a known-good backup and use a disposable spare target at least as large
   as the original disk. Keep the image on a different, identifiable local disk.
2. Boot the exact ISO being tested and open Deployment > Restore Macrium
   Reflect Image. Select the discovered image and spare disk by number.
3. Review the complete source and target layouts, model/capacity/serial/ID,
   every partition to be destroyed and the warnings. Cancel if the
   target or source protection is unclear. A duplicate original GUID must be
   disconnected before this restore is offered.
4. Confirm Y once. Let pre-erase block verification, restore, read-back and
   rescan finish. Preserve full errors/analytics and reinspect on any failure.
5. Shut down, remove recovery media and boot the restored disk. Confirm Windows
   sign-in, known files, an application and a second restart. Until the operator
   reports this result, Windows boot/sign-in verification remains pending.

## Commands

| Command | Phase | Purpose |
| --- | --- | --- |
| `restore.macrium.images` | Inventory | Find `.mrimg` files on connected drives. |
| `restore.macrium.inspect` | Inventory | Summary and index checksum; `Full=$true` also checks every data block. |
| `restore.macrium.targets` | Inventory | Eligible disks and the reason every other disk is excluded. |
| `restore.macrium.plan` | Simulation | Reviewed whole-disk plan for one explicit disk. |
| `restore.macrium.execute` | Execution | Verify, erase, write, read back. WinPE only; requires the exact plan, challenge and `Y`. |

The same functions can be used directly from Diagnostic PowerShell:

```powershell
Import-Module X:\EVAC\src\Restore\Prime.MacriumRestore.psd1
Get-PrimeMacriumImage -ImagePath 'E:\Backups\example-00-00.mrimg'
Test-PrimeMacriumImage -ImagePath 'E:\Backups\example-00-00.mrimg'
```

## File format notes

These notes describe the format as analyzed for this project; see
[format provenance](FORMAT-PROVENANCE.md) for how they were derived. The integer fields are little-endian. *Strings* use
a length prefix: one byte; if that byte is `0xFF`, a UInt16 follows; if that
is `0xFFFF`, a UInt32 follows.

### File layout

```
[ data blocks ...................... ][ metadata ............................ ][ 16-byte MD5 ]
0                               MetadataOffset                           FileLength-16
```

The last 48 bytes are: UInt64 `MetadataOffset`, the ASCII magic
`__79241006_2651_11D4_` (21 bytes), one zero byte, UInt16 format version (7),
then the MD5 of everything from `MetadataOffset` up to the MD5 itself.

### Metadata, in order

| Field | Notes |
| --- | --- |
| 8 bytes image ID | The hex prefix of the file name (`0CF0FE2485827633`). |
| UInt32 | Split-file number (0 for the first file). |
| String | Original image path, for example `F:\0CF0FE2485827633-00-00.mrimg`. |
| 32 bytes | Not interpreted. |
| String | Backup definition XML (`<backup_definition reflect="v8.0.7783">`): backup type, compression, `aes`, password, source disk/partitions, computer name, backup GUID. |
| UInt64 | Creation time, Unix seconds. |
| 12 bytes, UInt8, UInt32, 8 bytes | The UInt32 is the disk count (1). |
| 5 strings | Disk serial, (empty), model, firmware, description. |
| `DISK_GEOMETRY` | Int64 cylinders, UInt32 media type, UInt32 tracks/cylinder, UInt32 sectors/track, UInt32 bytes/sector. |
| Track 0 | sectors/track × bytes/sector bytes from LBA 0: MBR, GPT header and entries. |
| UInt64, UInt32 | Unknown (0), then the partition count. |
| Partition records | One per partition, each followed by its block index (below). |
| Footer | As above. |

### Partition record

| Offset / field | Meaning |
| --- | --- |
| +0 UInt64, +8 UInt64 | First byte and last byte (inclusive) on the disk. |
| +16 12 bytes | Not interpreted. |
| +28 UInt32 | MBR-style type (0x0C, 0x07, ...; 0x99 seen for MSR). |
| +32 UInt32, +36 UInt32 | Start LBA, sector count. |
| +40 12 bytes, +52 UInt8 | Not interpreted; original drive letter (0 = none). |
| String, String | Volume GUID path, label. |
| 15 bytes | Byte 0 = partition ordinal; rest not interpreted. |
| 0x5B bytes | +1 creation time; +5 UInt64 start; +13 UInt64 length; +0x51 UInt32 block size (64 KiB, or 0x22000 for the large NTFS volume). |
| String | Image file name (same as the header). |
| Index header, 38 bytes | UInt32 2, UInt32 1, UInt64 header file offset, UInt16 file number, UInt32 header length, MD5 of the header bytes. |
| UInt32 count, then count × 30-byte records | One record per block. |

For FAT the *header* is the reserved sectors plus the FATs (4 MiB in the sample).
It is stored uncompressed at the given file offset, and the blocks start after
it. For NTFS the header length is 0. Block *i* belongs at partition start +
header length + *i* × block size. It is clipped at the partition end; trailing
records beyond the end are empty.

Block record (30 bytes): Int64 file offset, 16-byte MD5 of the **decoded**
block, UInt32 (low 24 bits stored length, high 8 bits flags = 1), UInt16 file
number. A stored length of 0 means the block was not imaged (free space). The
restore leaves such blocks unwritten.

### Stored block

A 9-byte header: flags (bit 0 compressed, bit 1 long header; 2 = stored, 3 =
compressed), Int32 stored length including the header, Int32 decoded length.
Compressed data is a stream of 32-bit control words. They are read from bit 0;
bit 31 is a sentinel, so each word carries 31 items. A clear bit means one
literal byte. A set bit means a match or run, chosen by the low bits of the next
bytes (*f*):

| Low bits of *f* | Size | Meaning |
| --- | --- | --- |
| `..00` | 1 | Copy 3 bytes from offset `(f & 0xFF) >> 2`. |
| `..01` | 2 | Copy 3 bytes from offset `(f & 0xFFFF) >> 2`. |
| `..10` | 2 | Copy `((f >> 2) & 15) + 3` bytes from offset `(f & 0xFFFF) >> 6`. |
| `.011` | 3 | Copy `((f >> 3) & 31) + 3` bytes from offset `(f & 0xFFFFFF) >> 8`. |
| `0111` | 4 | Copy `((f >> 4) & 0x7FF) + 3` bytes from offset `f >> 15`; if that length field is 0, the next 8 bytes are Int32 length and Int32 offset (12 bytes in all). |
| `1111` | 3 | Run of byte `(f >> 16) & 0xFF`, length `(f >> 4) & 0xFFF`; if 0, an Int32 length follows (7 bytes). |

Low bits are written most significant first (`..01` means bit 0 set, bit 1
clear). Decoding
stops when the decoded length is reached. Every rule above was confirmed by
decoding all 432,280 blocks of the sample to their recorded MD5.

### Not yet known

- The fields marked *not interpreted*. They do not affect restoring the sample.
- How incremental and differential files reference earlier files (they are
  refused).
- The 512-byte `mrbm` record that sits just before the metadata
  (`bitmap_location`); it is not needed for a full restore.
- Encryption (refused).
