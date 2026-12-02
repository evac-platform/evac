# Windows volume recovery milestone

Restore confirmation offers **Y/y** to restore and stay in recovery, **R/r** to
reboot after verified success, or **S/s** to shut down after verified success.
The same choice covers any reviewed target preparation. Failure or cancellation
stays in recovery. See [completion choices](tui-interaction-model.md#restore-completion-choices).

November 25 cleaned-disk execution follow-up: after `diskpart clean`, target
discovery accepts the empty RAW disk. The layout provider now treats fresh RAW
state with zero partitions as already cleared, avoiding the native `Clear-Disk`
"disk has not been initialized" error before GPT initialization. The explicit
target, reviewed snapshot, confirmation and later layout verification remain
required. GPT/MBR disks still go through native clearing; uncertain or inconsistent
RAW state fails closed. Native clear progress repaint is suppressed locally.
The provider fix is included in November 25 r3. It has mocked Windows PowerShell
5.1 coverage and passed real guarded RAW-disk layout execution plus all six
separate layout-verification checks on a new disposable VHDX using that exact
ISO. Physical blank-disk image restore remains pending; see the
[r3 qualification](qualification/2026-11-25-raw-disk-release.md).

The physical `Windows-Test2` capture is a `WindowsVolumeCapture`, containing the
Windows NTFS volume only. Preserve that type. Existing generalized deployment
must continue rejecting it. A volume image is not a full disk backup, and source
checksum verification does not prove that restored Windows will boot.

## Implemented first slice -- read-only source inspection

`src/Restore/Prime.RestoreInspection.psd1` exports
`Get-PrimeWindowsVolumeRestoreSource`. Callers must explicitly supply the
repository UUID, exact repository root and Image Set UUID. The service checks
catalog availability and metadata contracts, requires one WIM at image index 1
and one Windows NTFS volume, hashes the complete image, and binds hashes of the
repository marker and four Image Set documents. Commit-marker repositories also
bind `COMMITTED`. Metadata and publication state are checked again after hashing.

Wrong identities, unsupported capture scope, ambiguous records, quarantine,
unverified state, corruption, traversal and reparse points fail closed. It reads
source content only; no target is discovered, selected, mounted or modified.

The returned `evac.volume-restore-source` record explicitly states
`AuthorizesMutation=false`, `NativeInspectionRequired=true` and
`BootQualification=Pending`. Synthetic bytes can satisfy its checksum checks;
this is deliberately not a native WIM validator. No executor may treat this
record as authorization, skip native inspection, or trust it without fresh source
and target revalidation. Stored WIM bytes and original volume capacity are
separate fields; compressed file size cannot establish target space needs.

The source inspection is now used by separate Windows volume restore planning,
execution and verification APIs. Generalized deployment retains its original
capture-type boundary.

The service also completed a read-only assessment of the physical Windows-Test2
Image Set: the full 22,861,691,145-byte checksum matched again, metadata remained
consistent, and original Windows volume capacity was 499,061,358,592 bytes. Its
serialized output passed the published JSON schema. This does not replace native
WIM content inspection or restore/boot testing.

## Restore implementation -- 2026-10-12

The Restore Windows Volume menu searches repositories on entry, then asks for
repository, image, empty Windows target and EFI partition by displayed number.
The technician reviews all mutations and answers Y once. Service-level content
confirmation remains bound to the exact plan internally. No disk is selected by
default and blank input cancels. Manual repository paths remain available.

The original prepared-target mode requires an already prepared GPT/UEFI disk, an empty NTFS basic
data Windows partition, and a FAT32 EFI partition with an accessible drive
letter. This mode does not mount, format, erase or repartition. Existing
Windows/data partitions are excluded. Use a separate disposable target for
qualification; the successful capture does not authorize replacing live Windows.

Planning and execution independently hash the image and metadata, inspect its
native WIM index and AMD64 architecture, and revalidate stable disk/partition
identities and access paths. Required Windows free space is expanded image bytes
plus the larger of 1 GiB or ten percent. EFI requires 32 MiB free. Source volume
requires 512 MiB free for disk-backed scratch and retained diagnostics.

Public APIs New-PrimeOfflineVolumeRestorePlan,
Invoke-PrimeOfflineVolumeRestore and Test-PrimeOfflineVolumeRestore share
private application machinery with deployment while preserving distinct
RestoreOfflineWindows and VerifyOfflineVolumeRestore operation types. Generalized
Deployment APIs still reject WindowsVolumeCapture and restore plans. Source
inspection remains read-only under src/Restore; application lives behind guarded
Deployment module APIs and public imaging/boot provider boundaries.

Execution journals image application, BCDBoot and bound restore evidence. It
refreshes target identities before boot files and evidence. Scratch, native
restore-dism.log and immutable journal snapshots are retained at
<repository-parent>/EvacEvidence/PrimeRestore/<operation UUID>, outside published images.
Failures stop without automatic retries; partially applied targets require
inspection and cannot be reused while nonempty. Evidence is written to
<WindowsRoot>/RecoveryPlatform/restore-evidence.json. Its shared-engine
DeploymentOperationId and DeploymentPlanFingerprint fields bind the restore
operation, with SchemaId evac.restore-evidence and OperationType
RestoreOfflineWindows identifying the separate workflow.

Read-only verification checks bound evidence, fresh identities, Windows core
files and registry hive presence, required storage drivers, EFI/BCD files and a
BCD Windows loader entry. It never loads hives or claims Windows boot success.
The TUI runs this verification automatically and includes outcomes in analytics.

## Preparing an empty target (2026-10-20)

For option 1, Restore does not create the target, so a technician prepares it
first. Options 2 and 3 below automate the explicitly approved target preparation.
The following manual procedure records the earlier disposable VM test. From the
TUI's Command Prompt, with the target disk number confirmed against `list disk`
(never the repository disk or the boot USB), this destructive diskpart script
produced a target the TUI accepted in the disposable VM:

```
select disk N
clean
convert gpt
create partition efi size=260
format quick fs=fat32 label=System
create partition msr size=16
create partition primary
format quick fs=ntfs label=Windows
assign letter=W
```

Then give the EFI partition its drive letter through the storage cmdlets:

```
powershell -c "Add-PartitionAccessPath -DiskNumber N -PartitionNumber 1 -AccessPath S:\"
```

Do not use diskpart `assign letter` on the EFI partition. WinPE then serves the
volume at that letter, yet `Get-Partition` reports only the volume GUID path, so
Restore finds no eligible EFI partition ("No eligible choices are available")
even though the partition is correct. Assigning the letter with
`Add-PartitionAccessPath` makes `S:\` appear in the access paths. The EFI
partition must have exactly one drive-letter path, so do not assign both.

## Overwrite options (2026-10-20)

### EFI preparation

Restore lists suitable existing FAT32 EFI partitions on the explicitly selected
GPT disk, including unlettered partitions. Their letters are assigned through
fresh stable-identity checks. An existing incompatible EFI partition is reported
instead of silently formatted or duplicated.

If EFI is absent, the review includes creating a new 260 MiB FAT32 EFI partition
and assigning access paths. Existing unallocated space is used first. Otherwise
only the selected empty NTFS Windows target may shrink, subject to Windows's
supported size and enough remaining capacity for the expanded image and margin.
Other partitions are neither shrunk nor formatted. Option 2 plans the same
preparation before its review and executes it after the approved Windows format.
An empty target is required at execution. A repository on the same disk is not
eligible for this preparation.

One approval covers target preparation, image application and verification.
The source is rechecked before mutations. Geometry changes, unsafe/ambiguous
identities, insufficient space or unsupported shrinking stop the operation.
Failures preserve partial-preparation evidence and require inspection before
retrying; the recovery flow never responds by wiping another disk.

### Queued single-check restore flow

The next build performs one complete SHA-256 read per TUI restore attempt.
An explicit attempt ID carries in-process verification custody through source
inspection, preparation, planning and execution. A read-only file handle denies
ordinary writes/deletes while Windows file/volume identity, size and write-time
checks confirm the current path still names that held image. The cached result
and WIM expanded-size inspection are reused only within this protected attempt.
Metadata and target identities remain freshly checked, including a source
recheck immediately before an approved wipe/format. No additional confirmation
is introduced.

Handles, hashes and inspection custody live privately in the restore module;
plans carry only an opaque attempt ID. A serialized/stale ID grants no reuse.
Cancellation, failure and completion release the handle. A new attempt hashes
again. Lost/changed custody or metadata invalidates reuse; unsupported file
identity/read protection falls back to full verification. Only content and
custody establish reuse, never the capture date or file timestamps alone.
DISM integrity/verification flags and final structural checks remain enabled.

New capture manifests save optional `VerifiedAtUtc` from the verification
report. The image list shows the capture date and saved verification timestamp
when available. Older manifests remain valid and display capture verification
status without inventing a verification timestamp. Dates are informative,
including when WinPE's clock is untrusted; they never bypass a fresh check.

Source update after the r2 physical retry: option 1 now lists existing safe
FAT32 EFI partitions even without a drive letter. After explicit EFI selection,
it uses the existing stable-identity-bound access-path service and refreshes
inventory before planning restore. It does not format or recreate the EFI
partition. Cancellation, unsafe or ambiguous partitions, and letter-assignment
failure stop before restore execution. This source change is not in r2.

For the already-built r2 ISO, full error details show the exact
`Add-PartitionAccessPath` command for the selected target's EFI partition.
Run that command in Diagnostic PowerShell, return to the menu, and retry
option 1. Do not infer disk/partition numbers from examples or wipe again.

Numeric USB serial numbers are valid disk stable identities when fresh storage
inventory reports exactly one matching stable disk ID. The restore/deployment
planner now uses this same guarded rule as capture; raw disk numbers, drive
letters, numeric partition IDs and ambiguous disk IDs remain rejected. Earlier
builds could reject a numeric repository serial only after a confirmed wipe or
format. If that happened, the image remains in the repository and the target
is already empty: retry with option 1 using the corrected build, without wiping
or formatting it again.

The 2026-11-24 source fix uses UInt64 operands when calculating the greater of
one GiB or ten percent of the expanded WIM size. Older builds could report a
generic image-verification failure when that margin exceeded Int32 capacity.
That arithmetic failure happens during inspection, before formatting or wiping;
it does not establish image corruption. The corrected build still verifies the
source and available target space before any erase.

After the image is chosen, Restore asks how the target should be prepared
([ADR 0010](decisions/0010-restore-target-preparation.md)). Blank or `1` keeps the
behavior above and erases nothing.

- **2. Replace a Windows partition.** Pick an NTFS Windows partition (the list
  shows how many items it holds) and an EFI partition. That one partition is
  formatted; every other partition on the disk is kept.
- **3. Wipe a whole disk.** Pick a disk. It is cleared and rebuilt as EFI
  260 MiB, MSR 16 MiB and Windows (the rest, with 2 MiB left unallocated), using
  the existing guarded layout executor. This is the manual diskpart procedure
  above, done safely.

Both read and verify the image first, so nothing is erased for an image that is
damaged or too large for the target. The repository disk, disks that look like
Ventoy boot media, unsafe or unknown-state disks and disks too small for the image
are never offered; the screen says why. One review names the disk, lists every
partition that will be destroyed, shows the new layout and the image checksum, and
asks one `y`. Drive letters are assigned automatically, then the restore runs from
that same approval and is planned, verified and checked again by the existing
services. If anything fails after the erase, the message says the disk was erased,
that the image is untouched in the repository, and to retry with option 1.

## Capturing a volume that was itself restored

A restored volume carries `RecoveryPlatform\restore-evidence.json`. Capturing
that volume and restoring the image used to fail after the image was applied,
because the evidence writer refused to replace an existing file, leaving the
target populated and unusable.

The target is verified empty before the image is applied, so a file found at that
path afterwards can only have come from the image. The writer now renames it to
`restore-evidence.previous-<earlier operation ID>.json` (or a timestamp when the
file is not readable evidence, for example zero-filled after a power-off) and
writes the new marker; the TUI says so. It never deletes or trusts the old file.
It still refuses, and stops, when the path is a directory or reparse point or the
marker was written by the same operation. The same rule applies to generalized
deployment evidence. Verified in WinPE with the image from the 2026-10-20
rehearsal, whose inherited marker was 960 zero bytes.

## When no target or EFI partition is eligible

Instead of one generic line, Restore now lists why each NTFS data partition was
left out (holds the repository, disk is not GPT, a safety flag, no single drive
letter, not empty), at most six lines. For the EFI partition it explains the
missing drive letter and shows the `Add-PartitionAccessPath` command above.

## Remaining acceptance gates

Native apply/boot provisioning passed on marked disposable VM storage for the
prepared-target candidate and both overwrite modes; see the
[October 20 qualification](qualification/2026-10-20-restore-overwrite-vm.md).
The WinPE fixture qualifies provider integration but cannot establish that the
user's captured Windows installation boots. A successful genuine restored Windows
boot with expected installation identity and separate physical disposable-target
qualification of the overwrite modes remain required before release qualification.

Later: original EFI/MSR/WinRE capture and reconstruction for full-machine recovery,
broader hardware/storage/encryption coverage and an explicit resume policy.


Mounted EFI read-only assessment: WinPE can omit the partition IsReadOnly value
for a mounted FAT32 EFI volume. Storage then reads GetVolumeInformationW flags
through the native volume GUID path; FILE_READ_ONLY_VOLUME supplies the boolean.
Missing or failed native results remain unknown and block Restore. Disk-level
read-only checks are independent. Discovery performs no test writes.
Reference: https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-getvolumeinformationw
