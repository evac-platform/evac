# Tests

`unit/` contains Pester tests whose host interactions are mocked and which do
not require ADK. `integration/` is reserved for explicitly provisioned Windows
and boot-test infrastructure. The repository does not automatically operate on
real disks.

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

On WS01, run the complete unit suite in Windows PowerShell with the explicitly
installed Pester version:

```powershell
Remove-Module Pester -Force -ErrorAction SilentlyContinue
Import-Module Pester -RequiredVersion 6.1.0 -Force
(Get-Module Pester).Version
if ((Get-Module Pester).Version -ne [version]'6.1.0') {
    throw 'Pester 6.1.0 is required on WS01.'
}
Invoke-Pester -Path ./tests/unit -CI
```

Windows Storage provider tests use client-only `MSFT_Partition` CIM fixtures
to retain native parameter-binding checks. Linux absent-command shims cannot
validate those native CIM types; passing Linux CI does not replace the Windows
suite. All storage mutations remain mocked on both hosts.
