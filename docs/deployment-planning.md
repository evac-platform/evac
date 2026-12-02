# Offline deployment planning

`Prime.DeploymentPlanning` creates immutable plans for one deliberately
bounded workflow: applying a verified generalized image to an existing Windows
partition and creating UEFI boot files on an existing EFI system partition.
`Prime.DeploymentExecution` can execute the bounded empty-target form of
that plan. It never partitions or formats a disk, clears an existing Windows
installation, or claims that Windows booted.

## Required selections

The technician or future launcher must supply all of the following:

- the repository UUID, path, and stable disk and partition identities;
- the permanent ImageSetId and image index;
- the target disk, Windows partition, and EFI system partition stable
  identities;
- a semantic GPT/UEFI layout snapshot binding both selected partitions to that
  disk;
- current access roots and recorded target sizes; and
- a provider ID fixed before the plan is displayed.

Disk numbers and drive letters are rejected as stable identities. The
repository partition cannot be either target partition, and repository and
target paths must be independent. A repository on another partition of the
same physical disk is allowed only with a prominent plan warning. Windows and
EFI targets must have independent access roots.

Only an `Available` `GeneralizedDeployment` Image Set can be planned. The plan
binds the selected image index, exact path, recorded SHA-256 and size, and the
current manifest hash. Actual image integrity and all stable target identities
are revalidated by the executor immediately before mutation.

The technician TUI catalogs an explicitly selected repository and accepts only
an eligible generalized Image Set for Deployment. It reviews a guarded
empty-target plan, obtains the workflow's exact confirmation, executes through
shared commands and retains separate verification. Ordinary Windows volume
captures belong in Restore Windows Volume. The UI implements no DISM/storage
mutations, and an acknowledged existing Windows installation does not enable
an unreviewed overwrite. See [the restore boundary](volume-restore.md).

## Summary and confirmation contract

The plan enumerates exactly three mutations:

1. apply the selected image to the existing Windows partition; and
2. create or replace UEFI boot files on the selected EFI system partition; and
3. write a deployment evidence marker beneath the applied Windows root.

It explicitly records that repartitioning and formatting are false. If an
offline SYSTEM hive indicates an existing Windows installation, planning stops
unless the caller separately acknowledges its replacement. The immutable plan
also carries the deliberate confirmation phrase `DEPLOY <TargetDiskStableId>`.
The executor requires that exact phrase as well as the displayed plan identity,
then revalidates the repository marker, manifest hash, image size and SHA-256,
target stable identities, parent disk, sizes, target roots, and fresh storage
safety state immediately before the first mutation. The target disk and both
target partitions must remain explicitly addressable, online, writable, and
unrelated to the active boot or system environment. The Windows target must
remain a supported data partition, the system target must remain an EFI system
partition, and the initial executor requires the Windows target to remain
empty. A plan that detected and acknowledged an existing Windows
installation is intentionally non-executable until a separately reviewed
clearing workflow enumerates every deletion.

## Separate verification

`New-PrimeOfflineDeploymentVerificationPlan` produces a non-mutating plan
for image metadata, Windows files, offline registry and OS state, UEFI boot
files and BCD, and boot-critical drivers. Its success assertion is
`OfflineDeploymentVerification: Passed`. That assertion means only that the
offline checks passed; boot qualification remains a separate result. The
verification service checks the exact deployment evidence, stable target
identities, core Windows and registry files, UEFI boot manager and BCD files,
and boot-critical drivers. It does not load hives or semantically inspect BCD.

Both services have mocked unit coverage. A marked integration harness now
creates one new fixed-path VHDX, persists the exact plan and challenge, requires
a separate target-bound execution invocation, and retains a separate read-only
verification result. The harness has not yet completed a real generalized-image
run, so execution and boot remain unqualified and restricted to disposable UEFI
infrastructure.

## Generalized capture and first-boot qualification

The owner confirms on 2026-12-01 that generalized Windows capture/deployment has
not been tested end to end. The capture planner has generalized metadata and
explicit-declaration support, while the normal capture TUI currently requests
WindowsVolumeCapture. Complete the explicit generalized-capture route and use a
Sysprep-prepared disposable reference VM before qualifying deployment to a
separate prepared UEFI target and first-boot/OOBE behavior. See the
[ordered implementation and qualification plan](vhdx-restore-planning.md).
