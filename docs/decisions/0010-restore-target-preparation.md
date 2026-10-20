# ADR 0010: Restore target preparation (wipe a disk or replace a partition)

- Status: Accepted
- Date: 2026-10-20

## Context

Restore only applies a Windows volume image to an empty, already prepared NTFS
partition with an accessible FAT32 EFI partition, and never formats or
repartitions. The 2026-10-20 VM rehearsal showed the manual preparation (diskpart
plus drive letters) is slow and easy to get wrong: diskpart's `assign letter` on
an EFI partition is invisible to the storage layer, so Restore found no target.
The technician asked for an option to overwrite a drive with an image, either by
wiping it or by replacing only the Windows partition, with a single review and
one Y.

## Decision

Restore gains a preparation choice after the image is selected, defaulting to
the option that erases nothing:

1. Use an existing empty Windows partition (unchanged behavior).
2. Replace a Windows partition: format that one NTFS partition, keep the rest.
3. Wipe a whole disk: clear it and rebuild EFI, MSR and Windows, then restore.

New code lives in `Recovery.RestorePreparation` and reuses what already exists:

- Whole-disk wiping is **not** reimplemented. Option 3 plans with
  `layout.simulate` and executes with `layout.execute` (ADR 0007), so it keeps
  that executor's journaling, stable-identity rediscovery, snapshot fingerprint
  and `ERASE <identity>` challenge. This module only builds the layout (EFI
  260 MiB, MSR 16 MiB, Windows the remainder rounded down to 1 MiB, leaving 2 MiB
  unallocated), because a volume capture has no disk layout of its own.
- Option 2 is a separate, single-mutation plan (`ReformatWindowsPartition`)
  with a content-bound challenge `ERASE <partition identity>`. The executor
  revalidates by stable identity, refuses the repository partition and any
  boot/system/read-only/offline/protected/unknown-state target, checks geometry
  against the reviewed plan, journals the step, formats only the partition it
  matched, and re-reads the result.
- Candidate selection is read-only (`restore.targets`) and reports a reason for
  every disk or partition it excludes. It never selects a target. Disks are
  excluded when they hold the repository, carry Ventoy boot media (a `VTOYEFI`
  partition), are unsafe or unknown, or are too small for the image.
- After preparing the target, `restore.target.access-paths` gives the Windows and
  EFI partitions one drive letter each through `Add-PartitionAccessPath`. All
  checks finish before any letter is assigned. It changes drive letters only.
- Before anything is erased, `restore.inspect` reads and hashes the image and
  runs native inspection, and reports the free space the restore needs. A disk
  or partition smaller than that is never offered.

Confirmation follows the 2026-10-11 capture requirement: one review that names
the disk (model, size, bus, serial), lists every partition that will be
destroyed, shows the new layout and the image checksum, and one `y`. The service
challenges are generated and consumed internally. The restore that follows runs
from the same approval (`-PreApproved`); it is still planned, challenged and
verified by the existing services, so image and target are revalidated and the
image is hashed again.

## Consequences

The erase is approved before the restore plan exists, because the new partitions
do not exist yet. The pre-erase image check and capacity check exist to make a
failed restore after an erase unlikely; if one still happens, the message says
the disk was erased, that the image is untouched, and how to retry with option 1.

Reading and hashing a large image happens three times in option 2 or 3 (inspect,
plan, execute). That is deliberate for now and a possible later optimization.

Native commands stay behind mockable functions; automated tests mock all of them.
Real execution of options 2 and 3 is qualified only on marked disposable VM
storage ([2026-10-20 record](../qualification/2026-10-20-restore-overwrite-vm.md))
until physical hardware qualification.
