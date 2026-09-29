# Bare-metal layout planning

`Recovery.LayoutPlanning` creates destructive plans for one bounded target:
reconstructing an exact GPT/UEFI partition layout on a technician-selected
disk. Planning and verification do not execute storage mutation commands. A
separate execution service and provider implement the initial EFI/MSR/Windows
subset.

## Inputs and fail-closed checks

The caller supplies a stable target disk identity, a current disk snapshot, an
ImageSetId, and that Image Set's semantic layout document. A disk number or
drive letter is rejected as identity. The snapshot must match the selected
stable identity and explicitly report disk size plus boot, system, read-only,
and offline state as Boolean values. Every current partition must carry bounded
offset, size, and type geometry in the fingerprint.

Planning refuses a disk when any of those states is unknown or when the disk is
the boot disk, system disk, read-only, or offline. There is no override. An
executor rediscovers the disk and matches the complete snapshot
fingerprint immediately before its first mutation.

The technician TUI reaches planning only through `images.layout`, which reads
the validated layout document for one explicitly selected available Image Set.
It binds one exact stable disk identity to fresh storage inventory and rejects
unknown, boot, system, read-only, offline, or unaddressable target state before
simulation. The complete destructive plan is displayed but never retained;
the TUI does not create a confirmation challenge or invoke layout execution.

The initial layout contract accepts exactly one EFI, MSR, and Windows
partition, plus at most one WinRE partition. Order must be unique and
consecutive; every size is explicit and must fit the target disk. Filesystems
are fixed by role: FAT32 for EFI, none for MSR, and NTFS for Windows and WinRE.
No remainder is assigned heuristically; unallocated bytes are shown in the
plan.

## Mutation summary

The immutable plan enumerates clearing the selected disk, initializing GPT,
normalizing the automatic MSR partition that Windows Storage may create,
creating each exact partition, formatting applicable partitions, and setting
WinRE GPT attributes when present. Each planned partition has a plan-local
reference for later result correlation. The plan states that all existing data
will be destroyed and records the exact future confirmation phrase
`ERASE <TargetDiskStableId>`.

`New-RecoveryLayoutVerificationPlan` separately plans stable disk identity,
partition style, order, role, size, type GUID, filesystem, and WinRE attribute
checks. `DiskLayoutVerification: Passed` covers layout only; it does not imply
that an image was deployed or booted. `Recovery.LayoutVerification` executes
those read-only checks against normalized disk, partition, volume-filesystem,
GPT-type, and WinRE visibility metadata. It requires exact partition count,
offset order, size, type, and filesystem matches.

`Recovery.LayoutExecution` requires the exact content-bound confirmation and
revalidates a unique stable disk identity, complete snapshot, size, and safe
state before `ShouldProcess`. `microsoft.storage` then clears and initializes
only the derived disk number and formats only partition objects created by the
operation. It never selects by drive letter, label, ordering, or source
location. Each mutation is journaled, and cancellation is honored only between
native commands.

Post-initialization normalization accepts only an empty disk or exactly one
automatically created MSR partition. It removes only that partition object and
fails closed for any unexpected partition state, allowing the displayed
EFI/MSR/Windows order and sizes to be constructed exactly.

The initial executor rejects layouts containing WinRE because the Storage
cmdlets do not expose the required complete GPT attribute operation. It remains
unqualified for real recovery use; all automated mutation coverage is mocked,
and real tests require marked disposable disks in isolated UEFI infrastructure.
