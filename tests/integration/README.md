# Integration tests

Windows-only tests requiring ADK, WinPE, DISM, or storage fixtures belong here.
They must use disposable, isolated resources and remain disabled unless the
environment carries an explicit marker.

## Opt-in fixture checks

`Prime.MacriumFixture.Tests.ps1` reads one real `.mrimg` named by the
`EVAC_MRIMG_FIXTURE` environment variable, verifies it and confirms the file is
unchanged. It is read-only, skipped when the variable is unset and is not run by
CI. Use a small image of non-sensitive data; never commit the fixture.

## Current workflow evidence

The [October 20 rehearsal](../../docs/qualification/2026-10-20-vm-capture-restore-rehearsal.md)
exercised TUI capture, wipe, restore and canary recovery. The subsequent
[overwrite qualification](../../docs/qualification/2026-10-20-restore-overwrite-vm.md)
tested automatic whole-disk preparation and single-partition replacement with
one review/Y approval in the disposable WinPE VM. Both used a synthetic WinPE
source. They do not establish genuine restored Windows boot or physical
overwrite qualification; those remain the next gates in the
[roadmap](../../docs/roadmap.md).

The prepare/execute/verify harnesses below retain their explicit marker,
identity and exact-confirmation contracts. Their multi-invocation approvals are
distinct from the simplified technician TUI capture/restore sequence. Use the
[VM broker](../../broker/VM/README.md) only for its fixed disposable VM and
broker-owned VHDX fixtures; it cannot attach a physical drive.

## Staged WIM build integration

`Invoke-ScoutImageBuildIntegration.ps1` accepts any operator-supplied WIM;
it does not default to, discover, or preferentially select a repository
`boot.wim`. The source must be outside the disposable integration root and is
hashed before and after the build.

Prepare a dedicated empty directory on an elevated Windows test host, then add
the exact opt-in marker:

```powershell
$integrationRoot = Read-Host 'Path to a dedicated disposable integration directory'
New-Item -Path $integrationRoot -ItemType Directory
Set-Content `
    -LiteralPath (Join-Path $integrationRoot '.winpe-recovery-integration') `
    -Value 'WINPE_RECOVERY_DISPOSABLE_BUILD_ROOT' `
    -NoNewline
```

Run preflight and review its checks before integration:

```powershell
$sourceWim = Read-Host 'Path to your source WIM'
./build/Test-ScoutBuildPrerequisite.ps1 `
    -SourceWim $sourceWim `
    -ImageIndex 1

./tests/integration/Invoke-ScoutImageBuildIntegration.ps1 `
    -SourceWim $sourceWim `
    -ImageIndex 1 `
    -IntegrationRoot $integrationRoot `
    -WhatIf
```

These commands may run from a normal elevated Windows PowerShell 5.1 session.
They resolve ADK and WinPE tools from the canonical installation tree rather
than requiring `copype.cmd` or `MakeWinPEMedia.cmd` on `PATH`. Supply `-AdkRoot`
only for a nonstandard ADK installation; `-OptionalComponentRoot` remains an
explicit override for the component tree.

Actual execution additionally requires `-ConfirmIntegrationRun`. Existing
generated output additionally requires `-AllowOutputReplacement`. The harness
uses only the marked directory for work and output; it performs no disk or boot
mutation. Keep this test disabled in ordinary unit-test and CI runs.

This is Level 2 Windows/ADK validation, not boot qualification. After building,
boot that exact candidate in a disposable VM and follow
[`../qualification/README.md`](../qualification/README.md) to capture the
PowerShell runtime self-test evidence.

## Disposable GPT layout integration

`Invoke-PrimeLayoutIntegration.ps1` creates a new dynamic VHDX at one fixed
path beneath a separately marked directory. It never chooses an existing disk
by number or order. Preparation reports the exact stable identity; execution is
a separate invocation requiring that identity and the exact `ERASE <id>` phrase.

Create an empty dedicated directory and marker, then prepare the fixture from
an elevated Windows PowerShell 5.1 session:

```powershell
$layoutRoot = Read-Host 'Path to an empty disposable layout-test directory'
New-Item -Path $layoutRoot -ItemType Directory
Set-Content `
    -LiteralPath (Join-Path $layoutRoot '.winpe-recovery-layout-integration') `
    -Value 'WINPE_RECOVERY_DISPOSABLE_LAYOUT_ROOT' `
    -NoNewline
./tests/integration/Invoke-PrimeLayoutIntegration.ps1 `
    -IntegrationRoot $layoutRoot -Mode Prepare -ConfirmIntegrationRun
```

Review the returned VHD path and stable identity. Run `Mode Execute` only with
the exact returned `-ConfirmedTargetStableId`, exact `-ConfirmationText`, and
`-ConfirmIntegrationRun`. This test erases only the newly created VHD, retains
it for inspection, supports EFI/MSR/Windows only, and makes no boot claim.

## Disposable Windows-volume capture integration

`Invoke-PrimeCaptureIntegration.ps1` creates a synthetic offline source on
a new fixed-path VHDX and a separate image repository beneath a dedicated,
marked directory. The fixture is intentionally not a bootable Windows
installation; it qualifies exact source identity, guarded DISM capture,
journaling, Image Set metadata, and separate read-only WIM verification.

Create an empty directory and its marker, then prepare from an elevated Windows
PowerShell 5.1 session:

```powershell
$captureRoot = Read-Host 'Path to an empty disposable capture-test directory'
New-Item -Path $captureRoot -ItemType Directory
Set-Content `
    -LiteralPath (Join-Path $captureRoot '.winpe-recovery-capture-integration') `
    -Value 'WINPE_RECOVERY_DISPOSABLE_CAPTURE_ROOT' `
    -NoNewline
./tests/integration/Invoke-PrimeCaptureIntegration.ps1 `
    -IntegrationRoot $captureRoot -Mode Prepare -ConfirmIntegrationRun
```

Review the returned operation ID, complete three-mutation summary, and exact
`CONFIRM <operation-id>` phrase. Execution is a separate invocation requiring
all three values plus `-ConfirmIntegrationRun`. It captures only the exact
VHD-backed source into operation-owned staging. Verification evidence remains
proposed in memory; the harness neither persists it nor publishes the Image
Set, and it makes no boot or real-Windows-content claim.

After a successful capture, `PlanEvidence` reruns read-only verification and
creates a separate two-mutation evidence plan. `ExecuteEvidence` requires that
plan's exact `RECORD VERIFICATION <image-set-id>` phrase. Only after evidence
is recorded can `PlanPublication` create an atomic publication plan;
`ExecutePublication` again requires the displayed content-bound confirmation.
Each plan is retained as CLIXML and existing plan files are never replaced.

## Disposable existing-layout deployment integration

`Invoke-PrimeDeploymentIntegration.ps1` creates one new fixed-path VHDX,
formats only its new EFI and Windows partitions, and binds a caller-selected
available `GeneralizedDeployment` Image Set to their stable identities. The
source repository must be explicit and outside the disposable target root.
The harness never selects an existing disk by number or enumeration order.

Create an empty directory and its exact marker, then prepare the VHD-backed
target from an elevated Windows PowerShell 5.1 session:

```powershell
$deploymentRoot = Read-Host 'Path to an empty disposable deployment-test directory'
$repositoryPath = Read-Host 'Path to the explicit EvacImages repository'
$imageSetId = New-Object -TypeName System.Guid `
    -ArgumentList (Read-Host 'GeneralizedDeployment Image Set UUID')
New-Item -Path $deploymentRoot -ItemType Directory
Set-Content `
    -LiteralPath (Join-Path $deploymentRoot '.winpe-recovery-deployment-integration') `
    -Value 'WINPE_RECOVERY_DISPOSABLE_DEPLOYMENT_ROOT' `
    -NoNewline
./tests/integration/Invoke-PrimeDeploymentIntegration.ps1 `
    -IntegrationRoot $deploymentRoot `
    -Mode Prepare `
    -RepositoryPath $repositoryPath `
    -ImageSetId $imageSetId `
    -ImageIndex 1 `
    -ConfirmIntegrationRun
```

Review the persisted three-mutation plan and returned fingerprint. `Execute`
is a separate invocation requiring `-ConfirmIntegrationRun`, the exact plan
UUID, and the exact `DEPLOY <target-stable-id>` phrase. It applies only to the
new VHD-backed empty Windows partition and retains the execution result,
journal, and separate verification plan. Run `Verify` afterward to perform
structural read-only checks and retain their result. A passed verification is
not a boot claim; boot qualification requires a separately isolated VM using
the retained target VHDX.

## Disposable UEFI boot-repair integration

`Invoke-PrimeBootRepairIntegration.ps1` takes only a completed, structurally
verified deployment harness VHDX. The source VHDX must be detached and remains
unchanged. `Prepare` copies it to a separate marked root, verifies the copy's
SHA-256, mounts only that fixed copied path, and recoverably renames its BCD
store to `BCD.pre-repair` to create bounded `Repairable` evidence.

Create a separate empty directory and marker, then prepare the copied fixture:

```powershell
$repairRoot = Read-Host 'Path to an empty disposable boot-repair directory'
$deploymentRoot = Read-Host 'Path to a verified deployment integration directory'
New-Item -Path $repairRoot -ItemType Directory
Set-Content `
    -LiteralPath (Join-Path $repairRoot '.winpe-recovery-boot-repair-integration') `
    -Value 'WINPE_RECOVERY_DISPOSABLE_BOOT_REPAIR_ROOT' `
    -NoNewline
./tests/integration/Invoke-PrimeBootRepairIntegration.ps1 `
    -IntegrationRoot $repairRoot `
    -Mode Prepare `
    -SourceDeploymentRoot $deploymentRoot `
    -ConfirmIntegrationRun
```

Review the diagnosis, one-stage mutation, plan UUID, fingerprint, and exact
`REPAIR BOOT <target-stable-id>` phrase. `Execute` requires those exact values
and retains its result and journal. `Verify` separately runs file checks and
read-only BCDEdit enumeration and retains its result. The source deployment
VHDX is never attached or changed by this harness, and a successful offline
verification is not a boot claim.
