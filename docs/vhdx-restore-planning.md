# VHDX physical restore and generalized-image qualification

Status: initial same-capacity implementation, 2026-12-01. VHDX capture is owner-confirmed successful.
The [restore workflow](vhdx-restore.md) is implemented on the feature branch;
physical-hardware and Windows boot qualification remain pending. A
[synthetic WinPE VM restore](qualification/2026-12-01-vhdx-disk-restore-synthetic-vm.md)
passed full 1 GiB overwrite/read-back and offline-state checks; its generated
fixture does not qualify the real Windows capture workflow. The separate host test broker
passed upgrade/reinstall, unelevated access and SYSTEM reader checks; clean
first-time installation remains unqualified.
This document sets the remaining work order and does not
authorize writes to any disk.

## First: VHDX-to-physical-disk restore

Build a separate guarded whole-disk restore workflow for verified VHDX capture
sets. Do not route a VHDX container through the Windows-volume WIM deployment
path or treat the container file's bytes as the restored disk's logical bytes.

- Discover published capture sets and source disks, then require explicit
  source-to-target mapping using discovered stable identities. Never infer a
  destination from disk order, drive letter, capacity or label.
- Inspect source format, virtual capacity, sector geometry, partition layout,
  dependencies and capture manifest. Define supported inputs explicitly and
  refuse incomplete sets, unsupported parent chains and smaller targets.
- Reuse the existing read-only virtual-disk attachment/inspection boundary where
  appropriate. Verify source hashes and maintain read-only custody through the
  restore; exclude repository, source, active system and recovery boot media.
- Review the complete whole-disk overwrite and any separately required boot or
  GPT metadata repair before obtaining target-bound affirmative confirmation.
  Revalidate target identity, capacity and source custody immediately before
  the first write. Decide same-size/larger-disk and sector compatibility rules
  explicitly; no implicit partition resizing in the first revision.
- Restore the logical disk, including regions represented as zero in a sparse
  source. Verify restored logical content and partition/boot metadata before
  declaring write verification complete. Windows boot remains a separate test.
- Retain progress, failures and interrupted-write evidence. Cancellation must
  stop further writes and identify an incomplete destination; do not claim an
  automatic rollback or resume capability.

Implementation order: read-only discovery/plan and refusal tests; mocked native
writer and read-back tests; marked disposable-disk/VM qualification; then an
explicitly selected spare physical disk with immediate confirmation before
mutation. No existing physical target has been selected or authorized here.

## Second: genuine generalized Windows capture and deployment

Current code distinguishes GeneralizedDeployment from WindowsVolumeCapture.
The capture planner requires an affirmative generalization declaration, but the
normal TUI capture dispatch currently requests WindowsVolumeCapture. Deployment
accepts generalized images and has guarded empty-target execution plus separate
offline verification. The marked integration harness exists; a genuine
capture-to-deployment-to-first-boot run has not been qualified.

1. Add or complete an explicit generalized-capture path with discovered source
   choices and honest metadata. Do not relabel an ordinary backup as generalized
   or treat a metadata declaration as proof that Windows was generalized.
2. Prepare a disposable, licensed Windows reference VM and preserve a checkpoint
   or clone. Run Sysprep with generalize, OOBE and shutdown on that reference VM,
   then boot directly into the exact Scout/WinPE media for offline capture.
   Never generalize the user's working PC as part of this test.
3. Capture and verify a genuine GeneralizedDeployment image set, retaining the
   reference state and capture evidence. Check the actual Sysprep outcome.
4. Deploy through the existing generalized path to a separate marked disposable
   UEFI target with prepared empty Windows and EFI partitions, matching the
   executor's current supported scope. Exercise discovered target selection and
   explicit confirmation; do not assume that Deploy performs disk preparation.
5. Verify image integrity, Windows files, EFI/BCD, drivers and retained evidence,
   then boot the target through first-boot specialization/OOBE and verify normal
   Windows startup. Offline verification alone does not qualify Windows boot.
6. Add negative cases: ordinary capture refused by Deploy, absent/conflicting
   generalization evidence, unsupported target, changed source/target identity,
   cancellation and apply/boot-setup failure. Keep normal volume restore separate.

Microsoft references: [Sysprep generalization](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/sysprep--generalize--a-windows-installation?view=windows-11)
and [offline WIM capture/deployment](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/capture-and-apply-windows-using-a-single-wim?view=windows-11).
See the current [deployment contract](deployment-planning.md). Ranger follows
these recovery/deployment milestones; it remains its own Windows VHDX builder.
