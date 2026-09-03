# Bare-metal layout planning

`Recovery.LayoutPlanning` creates destructive plans for one bounded target:
reconstructing an exact GPT/UEFI partition layout on a technician-selected
disk. It does not execute storage commands.

## Inputs and fail-closed checks

The caller supplies a stable target disk identity, a current disk snapshot, an
ImageSetId, and that Image Set's semantic layout document. A disk number or
drive letter is rejected as identity. The snapshot must match the selected
stable identity and explicitly report disk size plus boot, system, read-only,
and offline state as Boolean values. Every current partition must carry bounded
offset, size, and type geometry in the fingerprint.

Planning refuses a disk when any of those states is unknown or when the disk is
the boot disk, system disk, read-only, or offline. There is no override. A
future executor must rediscover the disk and match the complete snapshot
fingerprint immediately before its first mutation.

The initial layout contract accepts exactly one EFI, MSR, and Windows
partition, plus at most one WinRE partition. Order must be unique and
consecutive; every size is explicit and must fit the target disk. Filesystems
are fixed by role: FAT32 for EFI, none for MSR, and NTFS for Windows and WinRE.
No remainder is assigned heuristically; unallocated bytes are shown in the
plan.

## Mutation summary

The immutable plan enumerates clearing the selected disk, initializing GPT,
creating each exact partition, formatting applicable partitions, and setting
WinRE GPT attributes when present. Each planned partition has a plan-local
reference for later result correlation. The plan states that all existing data
will be destroyed and records the exact future confirmation phrase
`ERASE <TargetDiskStableId>`.

`New-RecoveryLayoutVerificationPlan` separately plans stable disk identity,
partition style, order, role, size, type GUID, filesystem, and WinRE attribute
checks. `DiskLayoutVerification: Passed` covers layout only; it does not imply
that an image was deployed or booted.

Layout execution remains absent until it is implemented and tested exclusively
against marked disposable disks in isolated UEFI infrastructure.
