# VHDX restore progress overflow -- 2026-12-02

## Defect and correction

A physical restore reported that `Math.Max` could not convert 500,107,862,016
bytes to Int32. The progress loop initially sees the native worker's zero total.
Windows PowerShell 5.1 can cache the Int32 overload selected by
`Math.Max(1, TotalBytes)` and throw when the same call site later sees the disk
capacity. This happens after the copy worker starts, so the destination must be
treated as incomplete and left offline after failure.

Scout 1.2.2.1 explicitly selects floating-point overloads for progress arithmetic.
Storage sizes, copy lengths, identity checks, source custody and verification
remain unchanged. Active-worker tests now exercise the initial zero total and
subsequent disk-sized total instead of bypassing the progress loop.

## Automated evidence

- Windows PowerShell 5.1 full suite: 1,376 passed, zero failed, one skipped.
- Focused restore file: 37 passed, including the reported capacity, 4 TiB,
  completion and zero-total cases, cleanup and offline-state assertions.
- An isolated copy with the original expression: 35 passed, two failed. Both
  large-disk cases reproduced the Int32 conversion error; production source was
  never reverted for this check.
- PowerShell 7 full suite: 1,375 passed, one failed, one skipped. The failure
  concerned an unrelated Builder child process lacking `Import-PowerShellDataFile`
  in its inherited module environment. All five tests in that file passed after
  setting the Windows PowerShell module paths inside the test process.
- Repository policy and PowerShell syntax validation passed.

The [Windows test-host instructions](../testing-and-qualification.md#windows-source-tests-host-module-path-isolation)
document the Builder inspection failure, process-local module-path setup and
the distinction between a focused rerun and a clean full-suite run.
A later full consolidation check on the unchanged runtime source, with explicit
host isolation, passed 1,376 tests with zero failures and one skipped under
PowerShell 7.6.9/Pester 6.1.0. It used eight shards and completed in 315.3 seconds;
this later result does not rewrite the initial failed-run evidence above.

## Exact media and provenance

- Runtime fix commit: `41563f618f3d9be48693b1fe27780d903874d6eb`.
- Strengthened regression tests: `3a37b3f`.
- ISO: `EVAC-Scout-1.2.2.1.iso`, 738,631,680 bytes.
- ISO SHA-256: `27ff7be8c5d9231370fb522b077ca40bd497f788f74f95c3e4b7e05f2e3e8210`.
- WIM: 680,304,043 bytes.
- WIM SHA-256: `3356cd77e1b2d52954271a9d0ac600d0fd930182f5e5b6a4fe654f888799d1bf`.
- All 18 independent artifact checks passed, including source/profile checks.
  The ADK source was unchanged and the marked assembly workspace was removed.

Provenance correctly records a dirty source tree: only
`tests/unit/Prime.VhdxRestore.Tests.ps1` was being strengthened after the runtime
commit while planning this build. Those test changes were subsequently committed
as `3a37b3f`. The runtime payload matches the committed fix. This is qualification
media, not a tagged public release.

## Exact-ISO boot and native-counter check

The isolated Generation 2 VM booted this ISO using `Start-VMFromDvd`.
The first attempt stopped at a UEFI loader-failure screen; a retry reached the
EVAC main menu. A subsequent boot also reached the menu. Bootloader and BCD files
matched the previously qualified 1.2.2 ISO. Secure Boot was off.

Guest `wpeutil UpdateBootInfo` reported `Ramdisk:OpticalDrive`, and the running
configuration reported 1.2.2.1. The Command Prompt launched successfully.

A diagnostic check loaded the installed native `CopyJob` class, set only its
in-memory counters through reflection, and evaluated the progress expression
read directly from the installed module. The same call site produced 0%, 50%,
and 50% for zero, 500,107,862,016 and 4,398,046,511,104 total bytes respectively,
with completed bytes at half the total. It reported `PROGRESS PASS`.
No destination handle was opened and no disk restore was performed in this check.

The guest module SHA-256 matched the source:
`a6519169de65622fc2c5bd72acc27c5b518fa937d68b27c5603e0e779682269c`.
Console screenshots, build logs and verification JSON remain in ignored work
storage. The ISO copy on the owner's qualification share matched the qualified
SHA-256. The previous ISO was archived after verification; local `dist/` retains
1.2.2.1 and the exact 1.2.2 fallback. The qualification VM was shut down.

## Scope

This qualifies the overflow correction, exact media boot and native-counter
progress calculation. A complete physical 500 GB restore, restored Windows boot
and other physical-hardware behavior remain unqualified by this run. The earlier
[synthetic disk restore](2026-12-01-vhdx-disk-restore-synthetic-vm.md) remains the
separate native write/read-back evidence. See [restore scope](../vhdx-restore.md).
