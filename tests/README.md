# Tests

`unit/` contains Pester tests whose host interactions are mocked and which do
not require ADK. `integration/` is reserved for explicitly provisioned Windows
and boot-test infrastructure. The repository does not automatically operate on
real disks.

## Recorded results and remaining gates -- 2026-10-28

The [October 20 overwrite-restore qualification](../docs/qualification/2026-10-20-restore-overwrite-vm.md)
reports 707 unit tests passing under PowerShell 7 and Windows PowerShell 5.1.
The exact candidate also passed 18 artifact checks, UEFI WinPE VM boot and native
partition-replacement/whole-disk restore tests with a synthetic WinPE image and
canary. These are retained results, not a claim that this documentation update
reran the unit suite. Genuine restored Windows boot and physical overwrite-mode
qualification remain outstanding.

Linux CI runs repository policy/link checks, PowerShell syntax and mocked tests;
it can also be started manually with `workflow_dispatch`. It never assembles
ADK media or runs disk/boot tests. Check both failed tests and failed containers
under Windows PowerShell 5.1: strict mode can reject a scalar `.Count` even when
PowerShell 7 tests pass. Real Windows native parameter binding needs its own run.

The capture/restore TUI uses one combined review and simple affirmative approval.
The integration harnesses below deliberately retain separate explicit plan and
execution invocations; their exact-phrase inputs are harness/service contracts,
not the current technician capture/restore interaction.

## Isolated harnesses

Machine preparation tests combine real disposable-directory repository markers
with synthetic storage/Windows discovery and mocked native GPT results. They
check changed identities, marker contents, aggregate capacity and path redirects
without creating image staging or mutating storage. These are source-level
checks, not machine capture qualification; see
[capture preparation](../docs/machine-capture-preparation.md).

The `Prime.GptLayout` tests use synthetic Windows ABI buffers and mocked
before/after storage snapshots. The interop declarations compile without opening
a device. These tests qualify decoding and identity binding only; native GPT
device inspection still requires marked disposable VM qualification. See
[GPT inspection](../docs/gpt-layout-inspection.md).

Capture-planning tests use disposable directory fixtures. Real capture, build,
layout, deployment, or boot tests remain opt-in, marked, and isolated. The
layout harness uses a separately marked, newly created VHDX and requires a
second target-bound confirmation invocation before partition mutation.
The capture harness likewise uses a new marked VHDX and isolated repository;
its persisted plan requires a separate exact confirmation before DISM capture.
The deployment harness creates a new marked VHDX with explicit EFI and Windows
targets, consumes only a caller-selected generalized Image Set, and separates
confirmed application from retained read-only structural verification.
The boot-repair harness copies only a detached, structurally verified deployment
VHDX, preserves the source hash, recoverably stages a missing-BCD condition on
the copy, and separates confirmed BCDBoot execution from verification.

The owner's Windows qualification environment uses Pester 6.1.0 in Windows
PowerShell 5.1. This is a recorded host configuration, not a requirement to use
that host. Linux CI installs Pester >=5.5.0 and <6 from the workflow. Example
for reproducing the owner-host run:

```powershell
Remove-Module Pester -Force -ErrorAction SilentlyContinue
Import-Module Pester -RequiredVersion 6.1.0 -Force
(Get-Module Pester).Version
if ((Get-Module Pester).Version -ne [version]'6.1.0') {
    throw 'This example expects Pester 6.1.0.'
}
Invoke-Pester -Path ./tests/unit -CI
```

Alternatively, replace the Invoke-Pester line above with an inspectable
result that checks container failures as well:

```powershell
$result = Invoke-Pester -Path ./tests/unit -PassThru
$result | Select-Object Result, PassedCount, FailedCount, FailedContainersCount, SkippedCount
if ($result.FailedCount -gt 0 -or $result.FailedContainersCount -gt 0) {
    throw 'Unit tests or test containers failed.'
}
```

For a faster run on any PowerShell 7.2+ host, `tools/Invoke-UnitTests.ps1`
shards the same `tests/unit` files across parallel `pwsh` processes (each with its
own module state), loads the mock-binding shims from `tests/CiShims.ps1`, and
fails on any test or container failure, missing summary, or nonzero child-process
exit (even if that child printed a passing summary). CI uses it; the plain `Invoke-Pester`
commands above remain valid.
On Windows, each shard removes its PowerShell 7 host module directory from the
inherited module search path after loading Pester, so Windows PowerShell 5.1
inspection workers can resolve their own system modules.

Windows Storage provider tests use client-only `MSFT_Partition` CIM fixtures
to retain native parameter-binding checks. Linux absent-command shims cannot
validate those native CIM types; passing Linux CI does not replace the Windows
suite. All storage mutations remain mocked on both hosts.

Use a fresh Windows PowerShell 5.1 host for the native Windows suite. A Windows
PowerShell 7 parent can pass incompatible module search paths to 5.1 inspection
workers; Linux CI is a separate platform-independent run. Keep the normal CI
error preference when invoking Pester: a blanket runner-level Stop preference
can terminate the initializer's intentional native-stderr refusal fixture
before its exit-code assertions. Product operations retain their own strict
error handling; this is guidance for reproducing the recorded test run.
