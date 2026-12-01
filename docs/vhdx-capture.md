# Offline server-to-VM VHDX capture

Current status (2026-11-30): source is on the **1.2 line**, selected after the
owner confirmed VHDX capture. Wider exact-media and recovery qualification
continues. This does not reconstruct missing evidence from the older attempt:
 The 1.1.1 laptop
capture reached verification but remains in `.partial` staging without saved
completion evidence. The operator reports passing structural checks and
successful Hyper-V boot of that capture. Full source-byte comparison, final
source restoration and publication remain unconfirmed. Power loss during
verification was suspected, not established. Destination-local logging added in
1.1.1.1 is part of current source for subsequent captures.
See the [operator report](qualification/2026-11-29-operator-status.md).
Retain the new capture's destination-local records through completion.

The original server migration was completed by another method. This is now a
general recovery workflow; the November 4 migration priority is historical.
Use **Capture > Capture Whole Disks to VHDX**. This separate
whole-disk workflow preserves partition tables, EFI/MSR/recovery partitions and
data. It does not generalize Windows, resize disks, change BCD, create a VM, or
extend the existing WIM image-set/restore contracts.

At the November 4 checkpoint the full Windows PowerShell 5.1 run passed 931 tests; subsequent focused
hardening checks also pass. Native GPT/MBR fixture capture with corrected
source `6a0e257` passed full logical comparison, source restoration and publication.
The r1 ISO passed all 18 artifact checks and exact-ISO boot/menu testing;
corrected candidate `WinPE-Recovery-VHDX-20261104-r2` passes 18 artifact checks
and booted from the exact ISO. On November 5, option 18 captured and verified
both disposable disks, restored their original flags and published the set.
Genuine server VM boot and application checks remain separate gates. See the
[qualification record](qualification/2026-11-04-vhdx-capture.md).

## Used-space capture

For the current read-only/offline refusal investigation, the portable
[source diagnostic kit](../tools/VhdxDiagnostics/README.md) runs from the tools
drive with existing Scout media. It saves discovery first and separately offers
reviewed disk-flag and volume-lock probes, retaining errors and cleanup results.
The kit does not change the capture engine or qualify the failed image.

The capture menu has a single mode, **used space with the disk taken offline**
(`Mode=UsedSpaceOffline`), for Windows (NTFS) disks only; it no longer asks for
a mode. On 2026-11-30 the online used-space (`Mode=UsedSpace`, which never
captured properly) and whole-disk menu choices were removed. The `WholeDisk` and
`UsedSpace` engine modes and their command-API wiring are retained but are not
offered or qualified. Linux and other non-Windows filesystems are refused. This mode does not request the read-only disk attribute.
It opens and locks each explicitly bound source filesystem volume, reads NTFS
boot/MFT/$Bitmap metadata through the source disk while the locks are held,
confirms the reviewed map digest,
then requires the selected disk to become offline. Locks are closed only after
offline state is confirmed. Copying and full sparse read-back require that disk
to remain offline; failure to lock, obtain the map or take the disk offline
stops before copying. Original disk flags are restored on all exit paths.
The locked metadata reader supports NTFS 3.0/3.1 with 512-byte logical sectors;
compressed/sparse/encrypted metadata and extended `$Bitmap` attribute lists
are refused. It validates MFT update sequences, data-run bounds and initialized
bitmap length, and must match the independently reviewed online map digest.
Filesystem metadata IOCTLs are not issued after locking: NTFS treats a locked
volume as dismounted (see [Microsoft's lock contract](https://learn.microsoft.com/en-us/windows/win32/api/winioctl/ni-winioctl-fsctl_lock_volume)).
This is a laptop test option, not a claim of hardware capture qualification.
`source-protection.json` and `failure.json` retain established protection state
on failed attempts as well as successful ones. Existing engine modes are unchanged.

Used space validates the
volume's native disk extent against the selected partition and turns the NTFS
bitmap into disk-relative ranges.

Used space keeps the original virtual capacity and partition layout. It preserves
the first and last MiB of each mapped NTFS area and all regions outside those
areas. Each source needs an accessible NTFS volume. Execution refreshes the
map while the source is read-only and aborts if the ranges changed since review.
Space estimates count the touched 2 MiB VHDX payload blocks, plus the greater of
1 GiB or 1% per disk. Publication requires matching preserved bytes and zero
reads from omitted ranges across the full virtual disk.
The reader checks the raw NTFS boot geometry and MFT location before using the
[Windows volume bitmap](https://learn.microsoft.com/windows/win32/api/winioctl/ni-winioctl-fsctl_get_volume_bitmap).
In a read-only WinPE probe on the disposable GPT fixture, the reader bound the
128 MiB data partition to its disk extent and reported 10,571,776 allocated bytes
in two ranges.

The sparse writer initializes a new Windows-created dynamic VHDX in private
staging using the [VHDX block allocation table specification](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-vhdx/af7334e6-ad2c-4378-9b81-afc1334a6ee7).
It never attaches the image writable. An isolated WinPE diagnostic run wrote an
8 MiB VHDX with a 16 MiB virtual disk and verified the complete logical
read-back through a read-only Windows attachment. The source included nonzero
bytes in an omitted range, which read back as zeros. This is a synthetic
writer check. Boot of a captured Windows disk still needs qualification.
The used-space manifest identifies `OfflineUsedSpaceVhdx` and records the
allocation-map digest. Its source logical hash describes the preserved source
bytes with omitted areas replaced by zeros.

## Capture the server

1. Record the firmware mode and every disk used by Windows, its applications and
   their data. Plan an outage and retain the existing recovery backup. Shut down the
   applications and Windows cleanly, then boot WinPE. No VSS/live capture exists.
2. Open option 18. Explicitly select **all** required source disks using the
   displayed numbers and stable identities. Each selected disk produces one
   VHDX; selecting the OS disk alone does not capture other disks' data.
3. Select a different disk's healthy writable NTFS destination partition, then
   enter a capture name. The review shows the space budget calculated from the
   allocation map before confirmation.
4. Review source identities, sizes, partition counts, original flags, boot
   recommendations, destination identity, output paths and all mutations.
   **Y** acknowledges the clean shutdown and starts capture, verification,
   evidence and publication. Any other answer cancels. No exact phrases or
   repeated execution/evidence/publication prompts are required.
5. Wait for completion. Ctrl+C cancels native work before releasing its buffers
   or restoring source flags; a blocked storage driver can delay cancellation.
   Staging is retained on failure or cancellation.

Output goes to `EvacVhdxCaptures` on the explicitly selected partition.
Each operation creates `.vhdx-<operation UUID>.partial`; only after every disk
verifies and source flags restore does a same-volume rename publish
`VhdxCapture-<operation UUID>`. Existing output is never overwritten or resumed.
Preserve partial captures and `failure.json`. Source restoration errors block
publication and identify the affected stable ID; inspect disk state before
returning the physical server to service.

## Contents and verification

- `disk-001.vhdx`, `disk-002.vhdx`, etc., in explicit selection order.
- `plan.json` records the reviewed identities, original flags and mutations.
- `verified-disks.json` preserves completed disk evidence if a later disk fails.
- `capture-set.json`, schema `evac.vhdx-capture-set` version `1.0`,
  records source layouts, geometry, verification, file SHA-256 and runtime
  provenance. `BootTested` and `ApplicationTested` remain false. It is not a WIM
  repository image-set manifest.
- `SHA256SUMS` contains each VHDX file's SHA-256 for verifying copies.

Verification checks logical capacity/sector geometry, attaches each image
**read-only without drive letters**, and compares every logical byte and the
full logical SHA-256 against its still-offline/read-only source. It detaches
the image before restoring source flags. File hashes and logical disk hashes
serve different purposes. Container creation, partition-table inspection or a
matching file checksum alone cannot publish a capture set.
The [capture-set schema](../schemas/vhdx-capture-set.schema.json) defines the
export contract; the execution guard additionally enforces byte-count and hash
agreement across source and image.

## Supported scope

Inputs must be explicitly identified, healthy basic GPT/MBR disks with known
512/4096-byte sector geometry, up to 64 TiB each, and discoverable partitions.
Recognized filesystems are NTFS, ReFS and FAT/FAT32; reserved partitions are
preserved. Unknown/inaccessible layouts fail closed. MBR layouts with overlapping
extended/logical partition records are unsupported in this increment. Hyper-V
Generation 1 boot requires 512-byte logical sectors.

Every NTFS/ReFS and non-EFI FAT source volume needs a successful `NotEncrypted` assessment.
An exception applies only when WMI omits an NTFS WinRE or active boot partition:
the provider must report `Unsupported`, and an identity-bound read of the
physical partition must positively match the plain NTFS OEM signature, sector
geometry and boot signature. The verified offsets are recorded in the capture
set. This exception never accepts known encryption, suspended protection,
assessment errors, unknown states or ordinary data partitions. A WinRE
partition's presence does not itself mean the disk hosts the running WinPE;
running-OS and technician protections remain enforced.
Locked, unlocked-encrypted, protection-suspended and unknown BitLocker states
are rejected. The local ADK's WinPE-SecureStartup base/language packages support
assessment, including hidden volumes addressed by volume GUID.
WMI assessments accept exact drive roots or volume GUIDs; a directory mount
path is never substituted with its parent drive's encryption state. Sources already
offline whose layout/encryption state cannot be read need separate preparation;
planning never brings them online. Dynamic disks, Storage Spaces, unknown
backing, technician protection and running-environment disks are rejected.

All selected sources are made read-only and offline when Windows allows it.
Windows refuses these changes on a disk it considers critical, such as a
machine's own boot drive (storage error 41009, "Operation not supported on a
critical disk"). In that case the capture continues without them, because the
sources are cleanly powered-down machines and the full read-back comparison
rejects any change made during capture. Each disk's `SourceProtection` in
`capture-set.json` records the flags actually in effect and Windows's refusal
text, so an unprotected capture is never mistaken for a protected one. Any
other flag error still fails the capture. Stable identities
and layouts are checked before every flag mutation. Original flags restore in
reverse order even on failure. Native creation also requests
`CREATE_VIRTUAL_DISK_FLAG_PREVENT_WRITES_TO_SOURCE_DISK`. Only new destination
images are attached, read-only for verification. The capture may include
deleted-space contents and adds no backup encryption.

## Capture records on the destination

From Scout 1.1.1.1, each new staging folder contains `capture-events.jsonl` on
the same selected disk as the VHDX. It records UTC timestamps, operation/build
identity, source-protection, capture, read-back, file hashing, source restoration
and publication stages. Native capture/read-back progress is recorded at most
every 15 seconds; each entry is flushed to disk. Hashing has start/end records.
The journal moves with the folder on successful publication. No separate WinPE
session log is needed to inspect these capture stages.

`<disk filename>.verification.json` is written after validated read-back and
before the full VHDX file hash. `source-restoration.json` records each attempted
source restoration. Existing `verified-disks.json`, `failure.json`,
`capture-set.json` and `SHA256SUMS` retain their roles; `failure.json` also names
the failed stage when available. A `.partial` folder or a last progress entry
does not establish completion. Read-back, restoration and publication must each
have their own evidence. Hard resets or destination loss can leave records
incomplete; older captures cannot gain missing historical evidence retroactively.

Journal initialization must succeed before changing source state. Later logging
failures warn without blocking source restoration; record writes still validate
the selected destination. These records supplement the existing full-byte and
publication gates and never override them.

## Bring up the VM

Copy the entire published set to VM storage and check `SHA256SUMS`. Retain the
capture and work from copies. Create a Hyper-V VM matching the recorded firmware
mode: **Generation 2 for UEFI**, **Generation 1 for BIOS/MBR**. The metadata's boot
recommendation is a hint; data-only disks cannot establish a VM generation.
Attach the boot disk and all data disks. Generation 1 boots its system disk
from IDE. Firmware NVRAM and RAID-controller configuration are not disk contents.

First boot with the virtual NIC disconnected or on an isolated test network.
The installation keeps its computer identity and configuration. Verify Windows
boots, all volumes/drive mappings are present, and network settings are correct.
Run the normal service/application checks and validate its data
before cutover. Check activation/licensing for the destination environment.
Avoid simultaneous production-network operation of the server and its clone.
Synthetic fixture success cannot establish genuine server boot or
application correctness.

## Boundaries and provenance

Commands: `capture.vhdx.inventory`, `capture.vhdx.plan`, `capture.vhdx.execute`.
Execution requires the unchanged plan, content-bound challenge, matching plan ID,
affirmative `Y`, explicit `CleanShutdownConfirmed`, valid runtime build identity,
and an independent WinPE check. Disks are never inferred from letters or ordering.

`Prime.VhdxCapture` owns planning and orchestration. `VhdxNative.cs` uses
Windows inbox VirtDisk/kernel APIs on amd64 and compiles in memory under
Windows PowerShell 5.1/.NET. No Hyper-V module, Disk2vhd, third-party binary or
new redistribution dependency is added. Manage-volume privilege is thread-scoped
and restored. Storage changes and native capture remain mockable boundaries.

Primary contracts: [CreateVirtualDisk](https://learn.microsoft.com/en-us/windows/win32/api/virtdisk/nf-virtdisk-createvirtualdisk),
[creation parameters](https://learn.microsoft.com/en-us/windows/win32/api/virtdisk/ns-virtdisk-create_virtual_disk_parameters),
[source-write prevention](https://learn.microsoft.com/en-us/windows/win32/api/virtdisk/ne-virtdisk-create_virtual_disk_flag),
[read-only attachment](https://learn.microsoft.com/en-us/windows/win32/api/virtdisk/nf-virtdisk-attachvirtualdisk),
and [Hyper-V generations](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/plan/should-i-create-a-generation-1-or-2-virtual-machine-in-hyper-v).

The system-partition assessment boundary uses Microsoft's
[encryptable-volume class contract](https://learn.microsoft.com/en-us/windows/win32/secprov/win32-encryptablevolume)
and the original [libbde format research](https://github.com/libyal/libbde/blob/main/documentation/BitLocker%20Drive%20Encryption%20%28BDE%29%20format.asciidoc)
for identifying FVE volume headers. No libbde code or binary is bundled.
