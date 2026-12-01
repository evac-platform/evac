# Boot-repair diagnosis and planning

`Prime.BootRepairPlanning` separates bounded diagnosis, immutable planning,
approval, mutation, and separate verification. Planning remains read-only.
`Prime.BootRepairExecution` runs only a confirmed BCDBoot operation, while
`Prime.BootRepairVerification` uses file checks and read-only BCDEdit
enumeration. Neither service runs a storage-layout or registry-loading command.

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
The shared command layer exposes this exact read-only boundary as
`boot-repair.diagnose`; rejected identities, roots, or layout snapshots return
a normalized validation error and never advance to repair planning.

The technician TUI discovers offline Windows installations for numbered
selection, then lists accessible EFI partitions on that same disk for an
explicit numbered choice. Fresh inventory must resolve the bound disk and
both partitions uniquely on one GPT disk. It displays non-repairable
diagnosis results directly. Repairable evidence may advance only to
`boot-repair.simulate`; the TUI does not retain the diagnosis or plan, create a
confirmation challenge, or invoke repair execution. An existing BCD store
requires a separate exact acknowledgement before simulation.

## Repair plan

`New-PrimeBootRepairPlan` accepts only a `Repairable` diagnosis and binds its
identity and evidence fingerprint. The plan declares one mutation: create or
replace UEFI boot files on the selected system partition using the selected
offline Windows installation. It explicitly declares that no partition is
formatted and the disk is not repartitioned.

If a BCD store is already present, the caller must separately acknowledge its
possible replacement before a plan can be created. The plan records the exact
confirmation phrase `REPAIR BOOT <DiskStableId>`. The executor also requires
the displayed plan identity and repeats stable disk and partition identity, GPT
layout, root-path, repairability, and diagnosis fingerprint checks immediately
before mutation. The fresh inventory must still report the disk and both
partitions as explicitly addressable, online, writable, and unrelated to the
active boot or system environment. The Windows target must remain a supported
data partition and the system target must remain an EFI system partition;
missing or incorrectly typed safety state fails closed. Displayed mutation
fields must exactly match the parameters used by BCDBoot.

## Verification boundary

`New-PrimeBootRepairVerificationPlan` creates a separate non-mutating plan
for stable target identity, the Windows loader, UEFI boot manager, BCD store,
and a BCD Windows-loader path. Its success assertion is
`OfflineBootRepairVerification: Passed`, which does not mean Windows booted.
The verifier invokes `bcdedit /store ... /enum all /v` read-only and looks for
an offline `\Windows\System32\winload.efi` reference. It deliberately makes no
claim about firmware NVRAM, every BCD semantic, or successful boot.

Execution and verification have mocked unit coverage. A marked three-stage
integration harness can copy a detached, structurally verified deployment VHDX,
prove the source hash remains unchanged, recoverably stage a missing-BCD
condition on the copy, and retain separate execution and verification results.
The harness has not yet completed a real BCDBoot run, so repair and boot remain
unqualified and restricted to disposable UEFI infrastructure.
