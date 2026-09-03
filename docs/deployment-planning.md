# Offline deployment planning

`Recovery.DeploymentPlanning` creates immutable plans for one deliberately
bounded workflow: applying a verified generalized image to an existing Windows
partition and creating UEFI boot files on an existing EFI system partition.
It does not execute either mutation, partition or format a disk, or claim that
Windows booted.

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
must be revalidated by a future executor immediately before mutation.

## Summary and confirmation contract

The plan enumerates exactly two mutations:

1. apply the selected image to the existing Windows partition; and
2. create or replace UEFI boot files on the selected EFI system partition.

It explicitly records that repartitioning and formatting are false. If an
offline SYSTEM hive indicates an existing Windows installation, planning stops
unless the caller separately acknowledges its replacement. The immutable plan
also carries the deliberate confirmation phrase `DEPLOY <TargetDiskStableId>`.
A future executor must require that exact phrase as well as the displayed plan
identity, then revalidate source and target identity immediately before the
first mutation.

## Separate verification

`New-RecoveryOfflineDeploymentVerificationPlan` produces a non-mutating plan
for image metadata, Windows files, offline registry and OS state, UEFI boot
files and BCD, and boot-critical drivers. Its success assertion is
`OfflineDeploymentVerification: Passed`. That assertion means only that the
offline checks passed; boot qualification remains a separate result.

Both deployment and verification execution remain intentionally absent until
they have implementations and tests on marked disposable UEFI infrastructure.
