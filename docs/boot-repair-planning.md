# Boot-repair diagnosis and planning

`Recovery.BootRepairPlanning` separates bounded diagnosis, immutable planning,
approval, future mutation, and future verification. The current module performs
diagnosis and creates plans only. It never runs BCDBoot, BCDEdit, a storage
cmdlet, or a registry-loading command.

## Explicit target contract

Diagnosis requires a technician-selected disk, Windows partition, and EFI
system partition. Each is identified by a stable identity rather than a disk
number or drive letter. Current access roots are carried separately. A semantic
layout snapshot must bind both partitions to the selected disk and must declare
GPT with UEFI boot mode. The partition identities and access roots must be
distinct.

The bounded diagnosis checks only for:

- offline SYSTEM and SOFTWARE hives;
- `Windows/System32/winload.efi`;
- `EFI/Microsoft/Boot/BCD`; and
- `EFI/Microsoft/Boot/bootmgfw.efi`.

It reports `Repairable` when the selected Windows installation is structurally
present but a UEFI boot artifact is absent, `Unsupported` when the Windows
installation is incomplete, and `ArtifactsPresent` when all listed files
exist. `ArtifactsPresent` is deliberately not named healthy: the module does
not parse BCD semantics or claim that Windows can boot.

The diagnosis includes a SHA-256 fingerprint over the selected identities,
paths, and boolean evidence. Planning rejects an altered diagnosis.
Its persisted shape is defined by
[`schemas/boot-diagnosis.schema.json`](../schemas/boot-diagnosis.schema.json).

## Repair plan

`New-RecoveryBootRepairPlan` accepts only a `Repairable` diagnosis and binds its
identity and evidence fingerprint. The plan declares one mutation: create or
replace UEFI boot files on the selected system partition using the selected
offline Windows installation. It explicitly declares that no partition is
formatted and the disk is not repartitioned.

If a BCD store is already present, the caller must separately acknowledge its
possible replacement before a plan can be created. The plan records the exact
confirmation phrase `REPAIR BOOT <DiskStableId>`. A future executor must also
require the displayed plan identity and must repeat stable-identity and evidence
checks immediately before mutation.

## Verification boundary

`New-RecoveryBootRepairVerificationPlan` creates a separate non-mutating plan
for the Windows loader, UEFI boot manager, BCD store, and BCD Windows-loader
entry. Its success assertion is `OfflineBootRepairVerification: Passed`, which
does not mean Windows booted.

Execution and semantic BCD inspection remain absent until supported Windows
APIs are implemented and tested on marked disposable UEFI infrastructure.
