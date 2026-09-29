# Offline deployment planning

`Recovery.DeploymentPlanning` creates immutable plans for one deliberately
bounded workflow: applying a verified generalized image to an existing Windows
partition and creating UEFI boot files on an existing EFI system partition.
`Recovery.DeploymentExecution` can execute the bounded empty-target form of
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

The technician TUI exposes only this simulation boundary. It catalogs one
explicit repository, binds the entered repository and target identities to a
fresh storage inventory, derives target sizes from that snapshot, and refuses
an active boot/system, offline, read-only, or otherwise unaddressable target.
An existing-Windows replacement acknowledgement must be entered explicitly
when applicable. The TUI displays the immutable plan but does not retain it,
create a confirmation challenge, invoke deployment, or clear any target.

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

`New-RecoveryOfflineDeploymentVerificationPlan` produces a non-mutating plan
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
